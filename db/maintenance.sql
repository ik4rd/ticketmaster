-- Q11 expireOrders: истёкшие заказы, до 100, SKIP LOCKED.
SELECT id
FROM orders
WHERE status = 'pending' AND expires_at <= clock_timestamp()
ORDER BY expires_at, id
LIMIT 100
FOR UPDATE SKIP LOCKED;

-- Q11: отметить заказы и освободить места ($1 ID).
UPDATE orders SET status = 'expired' WHERE id = ANY ($1);
UPDATE seats SET order_id = NULL WHERE order_id = ANY ($1);

-- Q12 claimChecks: захват до 50 платежей на проверку.
WITH
  due AS (
    SELECT order_id
    FROM payments
    WHERE
      status IN ('pending', 'refund_required')
      AND next_check_at <= clock_timestamp()
    ORDER BY next_check_at, order_id
    LIMIT 50
    FOR UPDATE SKIP LOCKED
  )
UPDATE payments p
SET next_check_at = clock_timestamp() + INTERVAL '60 seconds'
FROM
  due,
  orders o
WHERE p.order_id = due.order_id AND o.id = p.order_id
RETURNING p.order_id, p.status, o.amount, o.expires_at;
