"""
notification-worker: consumes "order.placed" events from RabbitMQ and "sends" the confirmation
email (mock: it writes the email to the log).

  exchange "orders" (topic) --routing key "order.placed"--> queue "notifications" --> this worker

Same image as payment-service, started with `python worker.py` (see docker-compose.yml).
Each message is acknowledged only after it was handled; if the worker crashes first,
RabbitMQ delivers the message again.
"""
import json
import os
import sys
import time

import pika

EXCHANGE, QUEUE, ROUTING_KEY = "orders", "notifications", "order.placed"


def log(msg, **fields):
    print(json.dumps({"time": time.strftime("%Y-%m-%dT%H:%M:%S"), "level": "info",
                      "service": "notification-worker", "msg": msg, **fields}), flush=True)


def handle(channel, method, properties, body):
    try:
        event = json.loads(body)
    except json.JSONDecodeError:
        log("dropping message that is not JSON", body=body[:200].decode(errors="replace"))
        channel.basic_ack(method.delivery_tag)
        return
    items = ", ".join(f'{i["qty"]} x {i["name"]}' for i in event.get("items", []))
    log("email sent (mock)",
        to=event.get("email"),
        subject=f'MiniShop order #{event.get("orderId")} confirmed',
        body=f'Hi {event.get("name") or "there"}, we received your order of {items}. '
             f'Total {event.get("currency")} {event.get("total")}. It ships to {event.get("city")}.',
        orderId=event.get("orderId"), requestId=event.get("requestId"))
    channel.basic_ack(method.delivery_tag)


def main():
    params = pika.ConnectionParameters(
        host=os.environ.get("RABBITMQ_HOST", "localhost"),
        credentials=pika.PlainCredentials(os.environ.get("RABBITMQ_USER", "minishop"),
                                          os.environ["RABBITMQ_PASSWORD"]),
        heartbeat=30)
    while True:  # reconnect forever: RabbitMQ may restart or start later than the worker
        try:
            conn = pika.BlockingConnection(params)
            ch = conn.channel()
            ch.exchange_declare(EXCHANGE, exchange_type="topic", durable=True)
            ch.queue_declare(QUEUE, durable=True)
            ch.queue_bind(QUEUE, EXCHANGE, routing_key=ROUTING_KEY)
            ch.basic_qos(prefetch_count=10)
            ch.basic_consume(QUEUE, handle)
            log("waiting for orders", queue=QUEUE)
            ch.start_consuming()
        except pika.exceptions.AMQPConnectionError as e:
            log("RabbitMQ not reachable, retrying in 5s", error=str(e) or type(e).__name__)
            time.sleep(5)
        except KeyboardInterrupt:
            sys.exit(0)


if __name__ == "__main__":
    main()
