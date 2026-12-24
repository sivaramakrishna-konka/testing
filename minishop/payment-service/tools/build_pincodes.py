"""
Build data/pincodes.json.gz (all Indian PIN codes) from the GeoNames postal code dump.

Source:  https://download.geonames.org/export/zip/IN.zip   (file IN.txt inside)
Licence: Creative Commons Attribution 4.0, (c) GeoNames, www.geonames.org.
         Credit is shown in the checkout page under the PIN code field.

Run it on the laptop when you want fresher data, then rebuild the payment-service image:

    mkdir -p /tmp/geonames && cd /tmp/geonames
    curl -O https://download.geonames.org/export/zip/IN.zip && unzip -o IN.zip
    python3 tools/build_pincodes.py /tmp/geonames/IN.txt data/pincodes.json.gz   # from payment-service/

IN.txt columns (tab separated):
    0 country  1 postal code  2 place name  3 state  4 state code  5 district  6 district code
    7 sub-district  8 sub-district code  9 latitude  10 longitude  11 accuracy

Output: {"<pin>": [["<place>", "<district>", "<state>"], ...], ...}   (gzip-compressed JSON)
"""
import csv
import re
import gzip
import json
import sys
from collections import defaultdict


# Head offices are the "main" area of a PIN: list them first so the form auto-selects them.
HEAD = re.compile(r"\s*\(?\b(H\.?\s?O|G\.?\s?P\.?\s?O)\.?\)?$", re.IGNORECASE)
SUFFIX = re.compile(r"\s+(H\.?\s?O|S\.?\s?O|B\.?\s?O)\.?$", re.IGNORECASE)


def rank(place):
    """0 = head/general post office, 1 = everything else."""
    return 0 if HEAD.search(place) else 1


def clean(place):
    """'Rajahmundry H.O' -> 'Rajahmundry' (G.P.O. is kept: 'Bangalore G.P.O.' is a real name)."""
    return SUFFIX.sub("", place).strip()


def main(src, dst):
    pins = defaultdict(list)
    seen = set()
    with open(src, encoding="utf-8", newline="") as f:
        for row in csv.reader(f, delimiter="\t"):
            if len(row) < 6:
                continue
            pin, place, state, district = row[1].strip(), row[2].strip(), row[3].strip(), row[5].strip()
            if not (pin.isdigit() and len(pin) == 6 and place):
                continue
            key = (pin, place, district, state)
            if key in seen:  # drop exact duplicates
                continue
            seen.add(key)
            pins[pin].append([place, district, state])

    for pin, areas in pins.items():
        areas.sort(key=lambda a: (rank(a[0]), a[0].lower()))
        cleaned, names = [], set()
        for place, district, state in areas:
            name = clean(place)
            if (name, district) not in names:   # "Kochi" and "Kochi H.O" would collide: keep one
                names.add((name, district))
                cleaned.append([name, district, state])
        pins[pin] = cleaned

    with gzip.open(dst, "wt", encoding="utf-8", compresslevel=9) as out:
        json.dump(dict(sorted(pins.items())), out, ensure_ascii=False, separators=(",", ":"))
    print(f"{len(pins)} PIN codes, {sum(len(a) for a in pins.values())} areas -> {dst}")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: build_pincodes.py IN.txt data/pincodes.json.gz")
    main(sys.argv[1], sys.argv[2])
