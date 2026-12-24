"""
payment-service (Python, FastAPI)

Public, through the gateway:
  GET  /api/locations/countries          all countries (ISO 3166, from pycountry), India first
  GET  /api/locations/pincode/{pincode}  India: areas, district and state for any 6-digit PIN
                                         (all 19,238 PIN codes, data (c) GeoNames, CC BY 4.0)

Internal only (the gateway has no route for /internal, so only order-service can call it):
  POST /internal/payments/charge         MOCK card payment: validates the card, approves or declines

No real money and no real card network. The full card number and CVV are never stored or logged;
only the brand and the last 4 digits leave this service.

Any card number with 12-19 digits is approved (no Luhn checksum: this is a mock), with a future
expiry and a 3-digit CVV (4 for Amex). Two numbers always decline, for testing failures:
  4000 0000 0000 0002   declined: card declined
  4000 0000 0000 9995   declined: insufficient funds
"""
import gzip
import json
import logging
import sys
import time
import uuid
from datetime import date
from pathlib import Path
from decimal import Decimal

import pycountry
from fastapi import FastAPI, HTTPException, Request
from pydantic import BaseModel


# ---------- JSON logs, like the other services ----------
class JsonFormatter(logging.Formatter):
    def format(self, record):
        out = {"time": self.formatTime(record, "%Y-%m-%dT%H:%M:%S"), "level": record.levelname.lower(),
               "service": "payment-service", "msg": record.getMessage()}
        out.update(getattr(record, "extra_fields", {}))
        return json.dumps(out)


handler = logging.StreamHandler(sys.stdout)
handler.setFormatter(JsonFormatter())
log = logging.getLogger("payment")
log.addHandler(handler)
log.setLevel(logging.INFO)
log.propagate = False


def info(msg, **fields):
    log.info(msg, extra={"extra_fields": fields})


app = FastAPI(title="payment-service", docs_url="/internal/docs", openapi_url="/internal/openapi.json")


@app.middleware("http")
async def access_log(request: Request, call_next):
    start = time.perf_counter()
    response = await call_next(request)
    if request.url.path != "/health":
        info("request", method=request.method, path=request.url.path, status=response.status_code,
             ms=round((time.perf_counter() - start) * 1000), requestId=request.headers.get("x-request-id", "-"))
    return response


@app.get("/health")
def health():
    return {"status": "ok"}


# ---------- locations ----------
# All Indian PIN codes, built by tools/build_pincodes.py from GeoNames (CC BY 4.0).
# Format: {"560001": [["Bangalore G.P.O.", "Bengaluru", "Karnataka"], ...]}; ~1 MB, loads in ~0.1 s.
with gzip.open(Path(__file__).parent / "data" / "pincodes.json.gz", "rt", encoding="utf-8") as f:
    PINCODES = json.load(f)
info("loaded PIN codes", count=len(PINCODES))

COUNTRIES = sorted(({"code": c.alpha_2, "name": getattr(c, "common_name", c.name)} for c in pycountry.countries),
                   key=lambda c: c["name"])
COUNTRIES = [c for c in COUNTRIES if c["code"] == "IN"] + [c for c in COUNTRIES if c["code"] != "IN"]


@app.get("/api/locations/countries")
def countries():
    return COUNTRIES


@app.get("/api/locations/pincode/{pincode}")
def pincode(pincode: str, country: str = "IN"):
    if country.upper() != "IN":
        raise HTTPException(404, "PIN code lookup is only available for India")
    if not (pincode.isdigit() and len(pincode) == 6):
        raise HTTPException(400, "an Indian PIN code has 6 digits")
    areas = PINCODES.get(pincode)
    if not areas:
        raise HTTPException(404, "PIN code not found")
    # Areas are ordered main post office first (tools/build_pincodes.py): the form selects that one.
    # Every area carries its own district/state, because a PIN can span two districts.
    city, state = areas[0][1], areas[0][2]
    return {"pincode": pincode, "country": "IN", "city": city, "state": state,
            "places": [a[0] for a in areas],
            "areas": [{"name": a[0], "district": a[1], "state": a[2]} for a in areas]}


# ---------- mock payments ----------
class ChargeRequest(BaseModel):
    orderRef: str
    amount: Decimal
    currency: str = "INR"
    cardNumber: str
    cardName: str
    expiry: str  # MM/YY
    cvv: str


DECLINES = {"4000000000000002": "card declined", "4000000000009995": "insufficient funds"}


def brand_of(number: str) -> str:
    if number.startswith("4"):
        return "Visa"
    if number[:2] in ("34", "37"):
        return "Amex"
    if 51 <= int(number[:2]) <= 55 or 2221 <= int(number[:4]) <= 2720:
        return "Mastercard"
    if number[:2] in ("60", "65", "81", "82") or number[:3] == "508":
        return "RuPay"
    return "Card"


def expiry_ok(expiry: str) -> bool:
    try:
        mm, yy = expiry.split("/")
        month, year = int(mm), 2000 + int(yy)
    except ValueError:
        return False
    if not 1 <= month <= 12:
        return False
    today = date.today()
    return (year, month) >= (today.year, today.month)


@app.post("/internal/payments/charge")
def charge(req: ChargeRequest, request: Request):
    rid = request.headers.get("x-request-id", "-")
    number = "".join(ch for ch in req.cardNumber if ch.isdigit())
    last4 = number[-4:] if len(number) >= 4 else ""
    brand = brand_of(number) if len(number) >= 4 else "Card"

    def declined(reason):
        info("payment declined", orderRef=req.orderRef, amount=str(req.amount), brand=brand, last4=last4,
             reason=reason, requestId=rid)
        return {"status": "declined", "transactionId": None, "brand": brand, "last4": last4, "reason": reason}

    if not 12 <= len(number) <= 19:
        return declined("card number must have 12 to 19 digits")
    if not expiry_ok(req.expiry):
        return declined("card expired or invalid expiry date")
    cvv_len = 4 if brand == "Amex" else 3
    if not (req.cvv.isdigit() and len(req.cvv) == cvv_len):
        return declined(f"CVV must be {cvv_len} digits")
    if not req.cardName.strip():
        return declined("name on card is required")
    if req.amount <= 0:
        return declined("invalid amount")
    if number in DECLINES:
        return declined(DECLINES[number])

    time.sleep(0.3)  # pretend to talk to a bank
    txn = "TXN-" + uuid.uuid4().hex[:12].upper()
    info("payment approved", orderRef=req.orderRef, amount=str(req.amount), currency=req.currency,
         brand=brand, last4=last4, transactionId=txn, requestId=rid)
    return {"status": "approved", "transactionId": txn, "brand": brand, "last4": last4, "reason": None}
