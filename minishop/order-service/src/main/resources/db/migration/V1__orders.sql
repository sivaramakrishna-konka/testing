-- Orders and their lines (Postgres). Flyway runs this once at the first start.
CREATE TABLE orders (
    id             BIGSERIAL     PRIMARY KEY,
    user_id        BIGINT        NOT NULL,
    user_email     VARCHAR(255)  NOT NULL,
    status         VARCHAR(30)   NOT NULL,
    total          NUMERIC(12,2) NOT NULL,
    currency       VARCHAR(3)    NOT NULL,
    ship_name      VARCHAR(100),
    ship_phone     VARCHAR(20),
    ship_line1     VARCHAR(200),
    ship_line2     VARCHAR(200),
    ship_place     VARCHAR(100),
    ship_city      VARCHAR(100),
    ship_state     VARCHAR(100),
    ship_pincode   VARCHAR(12),
    ship_country   VARCHAR(2),
    payment_txn    VARCHAR(64),
    card_brand     VARCHAR(20),
    card_last4     VARCHAR(4),
    failure_reason VARCHAR(255),
    created_at     TIMESTAMPTZ   NOT NULL
);
CREATE INDEX idx_orders_user ON orders (user_id, created_at DESC);

CREATE TABLE order_items (
    id         BIGSERIAL     PRIMARY KEY,
    order_id   BIGINT        NOT NULL REFERENCES orders (id) ON DELETE CASCADE,
    product_id VARCHAR(64)   NOT NULL,
    name       VARCHAR(200)  NOT NULL,
    image      VARCHAR(16),
    price      NUMERIC(12,2) NOT NULL,
    qty        INT           NOT NULL CHECK (qty > 0)
);
CREATE INDEX idx_order_items_order ON order_items (order_id);
