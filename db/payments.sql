-- Q5 saveCheckout: $1 заказ, $2 платёж, $3 ссылка.
UPDATE payments
SET
  provider_id = $2,
  checkout_url = $3
WHERE order_id = $1 AND (provider_id IS NULL OR provider_id = $2)
RETURNING order_id, provider_id, checkout_url;

-- Q6 applyPayment: блокировка заказа и платежа ($1).
SELECT * FROM orders WHERE id = $1 FOR UPDATE;
SELECT * FROM payments WHERE order_id = $1 FOR UPDATE;

-- Q6: сохранение результата ($1 заказ, $2 provider_id, $3 статус).
UPDATE payments
SET
  provider_id = $2,
  status = $3
WHERE order_id = $1;

-- Q6: оплатить заказ ($1); строка означает успех.
UPDATE orders
SET status = 'paid'
WHERE id = $1 AND status = 'pending' AND expires_at > clock_timestamp()
RETURNING id;

-- Q6: выпуск билетов ($1 заказ).
INSERT INTO tickets (order_id, event_id, seat_id)
SELECT order_id, event_id, seat_id FROM order_items WHERE order_id = $1;

-- Q6: подтверждение платежа ($1 заказ, $2 provider_id).
UPDATE payments
SET
  provider_id = $2,
  status = 'paid'
WHERE order_id = $1;

-- Q6: истечение брони ($1 заказ): статус и освобождение мест.
UPDATE orders SET status = 'expired' WHERE id = $1 AND status = 'pending';
UPDATE seats SET order_id = NULL WHERE order_id = $1;

-- Q6: запрос возврата ($1 заказ, $2 provider_id).
UPDATE payments
SET
  provider_id = $2,
  status = 'refund_required',
  refund_requested_at = clock_timestamp(),
  next_check_at = clock_timestamp()
WHERE order_id = $1;

-- Q13 getCheckout: $1 заказ, по строке на место.
SELECT
  p.provider_id,
  p.checkout_url,
  o.buyer_id,
  o.created_at,
  e.id AS event_id,
  e.title,
  e.city,
  e.venue,
  e.starts_at,
  i.seat_id,
  s.row_label,
  s.number,
  i.price
FROM payments p
JOIN orders o ON o.id = p.order_id
JOIN events e ON e.id = o.event_id
JOIN order_items i ON i.order_id = o.id
JOIN seats s ON s.event_id = i.event_id AND s.id = i.seat_id
WHERE p.order_id = $1
ORDER BY i.seat_id;
