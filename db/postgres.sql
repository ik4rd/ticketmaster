-- PostgreSQL 17. Схема контейнера postgres, запись на primary.
CREATE TABLE events (
  id uuid PRIMARY KEY,
  organizer_id uuid NOT NULL,
  title text NOT NULL,
  city text NOT NULL,
  venue text NOT NULL,
  starts_at timestamptz NOT NULL,
  published BOOLEAN NOT NULL DEFAULT FALSE
);
CREATE INDEX events_catalog ON events (city, starts_at, id) WHERE published;
-- Каталог: город, дата, только опубликованные.

CREATE TABLE orders (
  id uuid PRIMARY KEY,
  buyer_id uuid NOT NULL,
  event_id uuid NOT NULL REFERENCES events,
  idempotency_key uuid NOT NULL,
  request_hash text NOT NULL,
  amount BIGINT NOT NULL CHECK (amount > 0), -- копейки, RUB
  status text NOT NULL CHECK (status IN ('pending', 'paid', 'expired')),
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE (buyer_id, idempotency_key)
);
CREATE INDEX orders_buyer ON orders (buyer_id, created_at DESC, id);
CREATE INDEX orders_expiry ON orders (expires_at) WHERE status = 'pending';

CREATE TABLE seats (
  event_id uuid NOT NULL REFERENCES events,
  id INTEGER NOT NULL CHECK (id > 0),
  row_label text NOT NULL,
  number text NOT NULL,
  price BIGINT NOT NULL CHECK (price > 0),
  order_id uuid REFERENCES orders,
  PRIMARY KEY (event_id, id),
  UNIQUE (event_id, row_label, number)
);
CREATE INDEX seats_order ON seats (order_id) WHERE order_id IS NOT NULL;
CREATE TABLE order_items (
  order_id uuid NOT NULL REFERENCES orders,
  event_id uuid NOT NULL,
  seat_id INTEGER NOT NULL,
  price BIGINT NOT NULL CHECK (price > 0),
  PRIMARY KEY (order_id, seat_id),
  FOREIGN KEY (event_id, seat_id) REFERENCES seats (event_id, id)
);
CREATE TABLE payments (
  order_id uuid PRIMARY KEY REFERENCES orders,
  provider_id uuid UNIQUE,
  status text NOT NULL DEFAULT 'pending' CHECK (
    status IN ('pending', 'paid', 'failed', 'refund_required', 'refunded')
  ),
  checkout_url text,
  refund_requested_at timestamptz,
  next_check_at timestamptz NOT NULL DEFAULT clock_timestamp() + INTERVAL '60 seconds'
);
CREATE INDEX payments_due ON payments (next_check_at)
WHERE status IN ('pending', 'refund_required');
CREATE TABLE tickets (
  code uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES orders,
  event_id uuid NOT NULL,
  seat_id INTEGER NOT NULL,
  UNIQUE (event_id, seat_id),
  FOREIGN KEY (order_id, seat_id) REFERENCES order_items
);

-- Блокировка глобального лимита заказов.
CREATE TABLE booking_guard (id INTEGER PRIMARY KEY CHECK (id = 1));
INSERT INTO booking_guard (id) VALUES (1);
