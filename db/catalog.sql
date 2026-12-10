-- Q1 listEvents: $1 город, $2/$3 даты, $4 название, $5/$6 курсор.
WITH
  page AS (
    SELECT id, title, city, venue, starts_at
    FROM events
    WHERE
      published
      AND city = $1
      AND starts_at >= $2
      AND starts_at < $3
      AND title ILIKE '%' || $4 || '%'
      AND (starts_at, id) > ($5, $6)
    ORDER BY starts_at, id
    LIMIT 20
  )
SELECT
  e.id,
  e.title,
  e.city,
  e.venue,
  e.starts_at,
  min(s.price) AS min_price,
  max(s.price) AS max_price
FROM page e
JOIN seats s ON s.event_id = e.id
GROUP BY e.id, e.title, e.city, e.venue, e.starts_at
ORDER BY e.starts_at, e.id;

-- Q2 getEvent: $1 мероприятие.
SELECT
  e.id,
  e.title,
  e.city,
  e.venue,
  e.starts_at,
  min(s.price) AS min_price,
  max(s.price) AS max_price
FROM events e
JOIN seats s ON s.event_id = e.id
WHERE e.id = $1 AND e.published
GROUP BY e.id;

-- Q3 getSeats: $1 мероприятие, $2 пользователь или NULL.
SELECT
  s.id,
  s.row_label,
  s.number,
  s.price,
  CASE
    WHEN o.status = 'paid' THEN 'sold'
    WHEN o.status = 'pending' THEN 'reserved'
    ELSE 'free'
  END AS status
FROM seats s
JOIN events e ON e.id = s.event_id
LEFT JOIN orders o ON o.id = s.order_id
WHERE s.event_id = $1 AND (e.published OR e.organizer_id = $2)
ORDER BY s.id;

-- Q9 saveEvent: $1 ID, $2 организатор, $3–$6 реквизиты.
INSERT INTO events (id, organizer_id, title, city, venue, starts_at)
VALUES ($1, $2, $3, $4, $5, $6)
ON CONFLICT (id) DO NOTHING;

-- Q9: блокировка мероприятия ($1).
SELECT * FROM events WHERE id = $1 FOR UPDATE;

-- Q9: чтение схемы мест ($1).
SELECT id, row_label, number, price FROM seats WHERE event_id = $1 ORDER BY id;

-- Q9: обновление реквизитов черновика ($1–$5).
UPDATE events
SET
  title = $2,
  city = $3,
  venue = $4,
  starts_at = $5
WHERE id = $1;

-- Q9: удаление мест черновика ($1).
DELETE FROM seats WHERE event_id = $1;

-- Q9: вставка места ($1–$5).
INSERT INTO seats (event_id, id, row_label, number, price)
VALUES ($1, $2, $3, $4, $5);

-- Q9: обновление цены опубликованного ($1–$3).
UPDATE seats s
SET price = v.price
FROM (VALUES($2::INTEGER, $3::BIGINT)) AS v (id, price)
WHERE s.event_id = $1 AND s.id = v.id;

-- Q10 publishEvent: $1 мероприятие, $2 организатор.
UPDATE events
SET published = TRUE
WHERE
  id = $1
  AND organizer_id = $2
  AND EXISTS (SELECT 1 FROM seats WHERE event_id = $1)
RETURNING id;
