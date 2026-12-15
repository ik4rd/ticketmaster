-- Q4 reserveOrder: блокировка guard.
SELECT id FROM booking_guard WHERE id = 1 FOR UPDATE;

-- Q4: поиск заказа ($1 покупатель, $2 ключ).
SELECT * FROM orders WHERE buyer_id = $1 AND idempotency_key = $2;

-- Q4: число ожидающих платежей (лимит 2000).
SELECT count(*) FROM payments WHERE status IN ('pending', 'refund_required');

-- Q4: блокировка опубликованного мероприятия ($1).
SELECT id FROM events WHERE id = $1 AND published FOR SHARE;

-- Q4: блокировка выбранных мест ($1 мероприятие, $2 ID).
SELECT id, price, order_id
FROM seats
WHERE event_id = $1 AND id = ANY ($2)
ORDER BY id
FOR UPDATE;

-- Q4: создание заказа ($1 ID, $2 покупатель, $3 мероприятие, $4 ключ, $5 хеш, $6 сумма).
INSERT INTO orders
  (
    id,
    buyer_id,
    event_id,
    idempotency_key,
    request_hash,
    amount,
    status,
    expires_at
  )
VALUES
  ($1, $2, $3, $4, $5, $6, 'pending', clock_timestamp() + INTERVAL '10 minutes')
RETURNING *;

-- Q4: строки заказа ($1 заказ, $2 мероприятие, $3 ID мест).
INSERT INTO order_items (order_id, event_id, seat_id, price)
SELECT $1, event_id, id, price FROM seats WHERE event_id = $2 AND id = ANY ($3);

-- Q4: резерв мест ($1 заказ, $2 мероприятие, $3 ID).
UPDATE seats SET order_id = $1 WHERE event_id = $2 AND id = ANY ($3);

-- Q4: платёж ($1 заказ).
INSERT INTO payments (order_id) VALUES ($1);

-- Q7 listOrders: $1 покупатель, $2/$3 курсор.
WITH
  page AS (
    SELECT *
    FROM orders
    WHERE buyer_id = $1 AND (created_at, id) < ($2, $3)
    ORDER BY created_at DESC, id DESC
    LIMIT 20
  )
SELECT
  o.id,
  o.event_id,
  o.amount,
  o.status,
  o.expires_at,
  o.created_at,
  t.code,
  t.seat_id
FROM page o
LEFT JOIN tickets t ON t.order_id = o.id
ORDER BY o.created_at DESC, o.id DESC, t.seat_id;

-- Q8 getTicket: $1 код билета, $2 покупатель.
SELECT
  t.code,
  t.order_id,
  t.event_id,
  t.seat_id,
  e.title,
  e.venue,
  e.starts_at,
  s.row_label,
  s.number,
  i.price
FROM tickets t
JOIN orders o ON o.id = t.order_id
JOIN events e ON e.id = t.event_id
JOIN seats s ON s.event_id = t.event_id AND s.id = t.seat_id
JOIN order_items i ON i.order_id = t.order_id AND i.seat_id = t.seat_id
WHERE t.code = $1 AND o.buyer_id = $2;
