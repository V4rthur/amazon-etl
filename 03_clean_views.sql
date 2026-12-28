/* Amazon Marketplace Project — TOZALASH + YULDUZSIMON MODEL (dw sxemasidagi VIEW lar).
   Ishlatish: 01 -> 02 -> 03 tartibida, o'sha bazada. Qayta ishga tushirish xavfsiz; raw o'zgarmaydi.
   Talab: SQL Server 2017+ (TRIM, CREATE OR ALTER).

   Umumiy qoidalar:
   - Dublikat: eng kichik ID qoladi, bog'langan qatorlar shu ID ga ko'chiriladi.
   - Test yozuvlar va orphan qatorlar (ularga bog'liq faktlar bilan) chiqariladi.
   - Mahsulot va buyurtma qatorlari stg jadvallarida saqlanadi (ichma-ich view'lar DirectQuery uchun juda sekin).
     raw o'zgarsa, shu skriptni qayta ishga tushiring.
   - Bekor qilingan (cancelled) buyurtmalar SAQLANADI: daromadga kirishini tahlil hal qiladi. */
IF SCHEMA_ID(N'dw') IS NULL EXEC(N'CREATE SCHEMA dw;');
IF SCHEMA_ID(N'stg') IS NULL EXEC(N'CREATE SCHEMA stg;');
GO

/* ===== ID xaritalari: xom ID -> toza ID. Xaritada yo'q ID = test yoki orphan ===== */
CREATE OR ALTER VIEW dw.map_seller AS
SELECT seller_id AS raw_seller_id,
       MIN(seller_id) OVER (PARTITION BY COALESCE(LOWER(TRIM(email)), CONCAT(N'#', seller_id))) AS seller_id
FROM raw.sellers
WHERE email IS NULL OR LOWER(email) NOT LIKE N'%@test.internal%';
GO

CREATE OR ALTER VIEW dw.map_customer AS
SELECT customer_id AS raw_customer_id,
       MIN(customer_id) OVER (PARTITION BY COALESCE(LOWER(TRIM(email)), CONCAT(N'#', customer_id))) AS customer_id
FROM raw.customers
WHERE email IS NULL
   OR (LOWER(email) NOT LIKE N'%@test.internal%' AND LOWER(email) NOT LIKE N'%@market-internal.com%');
GO

CREATE OR ALTER VIEW dw.map_product AS
SELECT p.product_id AS raw_product_id,
       MIN(p.product_id) OVER (PARTITION BY s.seller_id, LOWER(TRIM(p.title))) AS product_id,
       s.seller_id
FROM raw.products p
JOIN dw.map_seller s ON s.raw_seller_id = p.seller_id;
GO

/* ===== O'lchamlar (dim) ===== */
CREATE OR ALTER VIEW dw.dim_seller AS
SELECT s.seller_id,
       TRIM(s.seller_name) AS seller_name,
       LOWER(TRIM(s.email)) AS email,
       UPPER(TRIM(s.country)) AS country,
       s.joined_date,
       COALESCE(LOWER(TRIM(s.status)), N'unknown') AS status,
       s.business_type
FROM raw.sellers s
JOIN dw.map_seller m ON m.raw_seller_id = s.seller_id AND m.seller_id = s.seller_id;
GO

CREATE OR ALTER VIEW dw.dim_customer AS
SELECT c.customer_id,
       TRIM(c.full_name) AS full_name,
       LOWER(TRIM(c.email)) AS email,
       TRIM(c.city) AS city,
       UPPER(TRIM(c.country)) AS country,
       c.signup_date,
       CAST(CASE WHEN LOWER(TRIM(c.is_prime)) IN (N'1', N'y', N'yes', N'true')  THEN 1
                 WHEN LOWER(TRIM(c.is_prime)) IN (N'0', N'n', N'no',  N'false') THEN 0 END AS bit) AS is_prime
FROM raw.customers c
JOIN dw.map_customer m ON m.raw_customer_id = c.customer_id AND m.customer_id = c.customer_id;
GO

/* Narx/tannarx NULL yoki <= 0 bo'lsa: kategoriya medianasi (TZ 4-bo'lim).
   cost > price xato emas, zararli mahsulot deb qoldiriladi. */
CREATE OR ALTER VIEW stg.calc_product AS
WITH base AS (
    SELECT p.product_id, m.seller_id,
           TRIM(p.title) AS title,
           CASE WHEN k.c LIKE N'elec%'  THEN N'Electronics'
                WHEN k.c LIKE N'book%'  THEN N'Books'
                WHEN k.c LIKE N'home%'  THEN N'Home & Kitchen'
                WHEN k.c LIKE N'sport%' THEN N'Sports & Outdoors'
                WHEN k.c LIKE N'toy%'   THEN N'Toys & Games'
                WHEN k.c = N'beauty'    THEN N'Beauty'
                WHEN k.c = N'health'    THEN N'Health'
                WHEN k.c IN (N'fashion', N'apparel', N'clothing') THEN N'Fashion'
                ELSE N'Unknown' END AS category,
           TRIM(p.brand) AS brand,
           CASE WHEN p.price > 0 THEN p.price END AS price,
           CASE WHEN p.cost  > 0 THEN p.cost  END AS cost,
           p.list_date,
           LOWER(TRIM(p.status)) AS status
    FROM raw.products p
    JOIN dw.map_product m ON m.raw_product_id = p.product_id AND m.product_id = p.product_id
    CROSS APPLY (SELECT LOWER(TRIM(p.category)) AS c) k
), med AS (
    SELECT *,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY price) OVER (PARTITION BY category) AS med_price,
           PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY cost)  OVER (PARTITION BY category) AS med_cost
    FROM base
)
SELECT product_id, seller_id, title, category, brand,
       CAST(COALESCE(price, med_price) AS decimal(18,2)) AS price,
       CAST(COALESCE(cost,  med_cost)  AS decimal(18,2)) AS cost,
       list_date, status
FROM med;
GO

DROP TABLE IF EXISTS stg.product;
SELECT * INTO stg.product FROM stg.calc_product;
ALTER TABLE stg.product ALTER COLUMN product_id int NOT NULL;
ALTER TABLE stg.product ADD CONSTRAINT PK_stg_product PRIMARY KEY (product_id);
GO

CREATE OR ALTER VIEW dw.dim_product AS
SELECT product_id, seller_id, title, category, brand, price, cost, list_date, status FROM stg.product;
GO

CREATE OR ALTER VIEW dw.dim_date AS
SELECT d.[date],
       YEAR(d.[date]) AS [year],
       DATEPART(QUARTER, d.[date]) AS [quarter],
       MONTH(d.[date]) AS [month],
       DATEFROMPARTS(YEAR(d.[date]), MONTH(d.[date]), 1) AS month_start
FROM (
    -- shortcut: faqat 2024-2025 yillar, yangi yil ma'lumoti kelsa oraliqni kengaytiring
    SELECT TOP (DATEDIFF(DAY, '20240101', '20260101'))
           DATEADD(DAY, ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, CAST('20240101' AS date)) AS [date]
    FROM sys.all_columns
) d;
GO

/* ===== Faktlar (fact) ===== */
/* qty <= 0 chiqariladi; manfiy chegirma -> 0 (order_total shuni tasdiqlaydi); NULL narx -> mahsulot narxi. */
CREATE OR ALTER VIEW stg.calc_order_items AS
WITH x AS (
    SELECT i.order_item_id, i.order_id, p.product_id, p.seller_id, c.customer_id,
           CAST(o.order_ts AS date) AS order_date,
           LOWER(TRIM(o.status)) AS order_status,
           i.quantity,
           CASE WHEN i.unit_price > 0 THEN i.unit_price ELSE p.price END AS unit_price,
           CASE WHEN i.discount BETWEEN 0 AND 1 THEN i.discount ELSE 0 END AS discount,
           p.cost AS unit_cost,
           ROW_NUMBER() OVER (PARTITION BY i.order_id, p.product_id, i.quantity, i.unit_price, i.discount
                              ORDER BY i.order_item_id) AS rn
    FROM raw.order_items i
    JOIN raw.orders o       ON o.order_id = i.order_id
    JOIN dw.map_customer c  ON c.raw_customer_id = o.customer_id
    JOIN dw.map_product mp  ON mp.raw_product_id = i.product_id
    JOIN dw.dim_product p   ON p.product_id = mp.product_id
    WHERE i.quantity > 0
)
SELECT order_item_id, order_id, product_id, seller_id, customer_id, order_date, order_status,
       quantity, unit_price, discount, unit_cost,
       CAST(quantity * unit_price * (1 - discount) AS decimal(18,2)) AS line_total,
       CAST(quantity * unit_cost AS decimal(18,2)) AS line_cost
FROM x
WHERE rn = 1;
GO

DROP TABLE IF EXISTS stg.order_items;
SELECT * INTO stg.order_items FROM stg.calc_order_items;
ALTER TABLE stg.order_items ALTER COLUMN order_item_id int NOT NULL;
ALTER TABLE stg.order_items ADD CONSTRAINT PK_stg_order_items PRIMARY KEY (order_item_id);
GO

CREATE OR ALTER VIEW dw.fact_order_items AS
SELECT order_item_id, order_id, product_id, seller_id, customer_id, order_date, order_status,
       quantity, unit_price, discount, unit_cost, line_total, line_cost
FROM stg.order_items;
GO

/* order_total toza qatorlardan qayta hisoblanadi; xom qiymat solishtirish uchun raw_order_total da. */
CREATE OR ALTER VIEW dw.fact_orders AS
SELECT o.order_id, c.customer_id, o.order_ts,
       CAST(o.order_ts AS date) AS order_date,
       LOWER(TRIM(o.status)) AS status,
       LOWER(TRIM(o.channel)) AS channel,
       UPPER(TRIM(o.ship_country)) AS ship_country,
       COALESCE(i.order_total, 0) AS order_total,
       o.order_total AS raw_order_total
FROM raw.orders o
JOIN dw.map_customer c ON c.raw_customer_id = o.customer_id
LEFT JOIN (SELECT order_id, SUM(line_total) AS order_total
           FROM dw.fact_order_items GROUP BY order_id) i ON i.order_id = o.order_id;
GO

/* Manfiy summa -> ABS. Takroriy to'lov O'CHIRILMAYDI, fraud vazifasi uchun belgilanadi.
   Tartib payment_id bo'yicha: takroriy to'lov sanasi asl to'lovdan oldin bo'lishi mumkin. */
CREATE OR ALTER VIEW dw.fact_payments AS
SELECT p.payment_id, p.order_id, c.customer_id,
       ABS(p.amount) AS amount,
       p.method, p.paid_ts,
       CAST(p.paid_ts AS date) AS paid_date,
       LOWER(TRIM(p.status)) AS status,
       CAST(CASE WHEN LOWER(TRIM(p.status)) = N'paid'
                  AND ROW_NUMBER() OVER (PARTITION BY p.order_id, ABS(p.amount), p.method, LOWER(TRIM(p.status))
                                         ORDER BY p.payment_id) > 1
                 THEN 1 ELSE 0 END AS bit) AS is_double_charge
FROM raw.payments p
JOIN raw.orders o      ON o.order_id = p.order_id
JOIN dw.map_customer c ON c.raw_customer_id = o.customer_id;
GO

/* Reyting 1-5 dan tashqarida bo'lsa qator chiqariladi. */
CREATE OR ALTER VIEW dw.fact_reviews AS
WITH x AS (
    SELECT r.review_id, p.product_id, p.seller_id, c.customer_id, r.order_id, r.rating, r.review_ts,
           CAST(CASE WHEN LOWER(TRIM(r.verified)) = N'yes' THEN 1 ELSE 0 END AS bit) AS is_verified,
           r.helpful_votes,
           ROW_NUMBER() OVER (PARTITION BY p.product_id, c.customer_id, r.order_id, r.rating, r.review_ts
                              ORDER BY r.review_id) AS rn
    FROM raw.reviews r
    JOIN dw.map_product p  ON p.raw_product_id = r.product_id
    JOIN dw.map_customer c ON c.raw_customer_id = r.customer_id
    WHERE r.rating BETWEEN 1 AND 5
)
SELECT review_id, product_id, seller_id, customer_id, order_id, rating, review_ts,
       CAST(review_ts AS date) AS review_date, is_verified, helpful_votes
FROM x
WHERE rn = 1;
GO

/* delivered < shipped bo'lsa delivered_date ishonchsiz -> NULL, is_on_time ham NULL. */
CREATE OR ALTER VIEW dw.fact_shipments AS
SELECT s.shipment_id, s.order_id, c.customer_id,
       CASE LOWER(TRIM(s.carrier))
            WHEN N'amazon logistics' THEN N'Amazon Logistics'
            WHEN N'fedex' THEN N'FedEx'
            ELSE UPPER(TRIM(s.carrier)) END AS carrier,
       s.shipped_date, d.delivered_date, s.promised_date,
       LOWER(TRIM(s.status)) AS status,
       s.warehouse,
       CAST(CASE WHEN d.delivered_date <= s.promised_date THEN 1
                 WHEN d.delivered_date >  s.promised_date THEN 0 END AS bit) AS is_on_time
FROM raw.shipments s
JOIN raw.orders o      ON o.order_id = s.order_id
JOIN dw.map_customer c ON c.raw_customer_id = o.customer_id
CROSS APPLY (SELECT CASE WHEN s.delivered_date >= s.shipped_date THEN s.delivered_date END AS delivered_date) d;
GO

/* refund > qator summasi bo'lsa qator summasigacha kesiladi. */
CREATE OR ALTER VIEW dw.fact_returns AS
WITH x AS (
    SELECT r.return_id, r.order_item_id, i.order_id, i.product_id, i.seller_id, i.customer_id,
           r.reason, r.return_date,
           CASE WHEN r.refund_amount > i.line_total THEN i.line_total ELSE r.refund_amount END AS refund_amount,
           LOWER(TRIM(r.status)) AS status,
           r.item_condition,
           ROW_NUMBER() OVER (PARTITION BY r.order_item_id, r.reason, r.return_date, r.refund_amount, r.status
                              ORDER BY r.return_id) AS rn
    FROM raw.returns r
    JOIN dw.fact_order_items i ON i.order_item_id = r.order_item_id
)
SELECT return_id, order_item_id, order_id, product_id, seller_id, customer_id,
       reason, return_date, refund_amount, status, item_condition
FROM x
WHERE rn = 1;
GO

/* Manfiy qoldiq -> 0; reserved qoldiqdan oshmaydi. reorder_point NULL qoladi: taxmin qilinmaydi. */
CREATE OR ALTER VIEW dw.fact_inventory AS
WITH x AS (
    SELECT i.inventory_id, p.product_id, p.seller_id, i.warehouse,
           CASE WHEN i.on_hand < 0 THEN 0 ELSE i.on_hand END AS on_hand,
           i.reserved, i.reorder_point, i.last_restock_date,
           ROW_NUMBER() OVER (PARTITION BY p.product_id, i.warehouse, i.on_hand, i.reserved, i.last_restock_date
                              ORDER BY i.inventory_id) AS rn
    FROM raw.inventory i
    JOIN dw.map_product p ON p.raw_product_id = i.product_id
)
SELECT inventory_id, product_id, seller_id, warehouse, on_hand,
       CASE WHEN reserved > on_hand THEN on_hand ELSE reserved END AS reserved,
       reorder_point, last_restock_date
FROM x
WHERE rn = 1;
GO

/* Manfiy spend -> ABS; clicks impressions'dan oshmaydi; NULL spend NULL qoladi (SUM uni o'tkazib yuboradi). */
CREATE OR ALTER VIEW dw.fact_ad_spend AS
SELECT a.ad_id, m.seller_id,
       TRY_CONVERT(date, REPLACE(a.ad_month, N'/', N'-'), 23) AS ad_month,
       a.campaign, a.impressions,
       CASE WHEN a.clicks > a.impressions THEN a.impressions ELSE a.clicks END AS clicks,
       ABS(a.spend) AS spend,
       a.attributed_sales
FROM raw.ad_spend a
JOIN dw.map_seller m ON m.raw_seller_id = a.seller_id;
GO

/* ===== O'z-o'zini tekshirish: biror qoida buzilsa skript xato beradi ===== */
DECLARE @bad nvarchar(max);
SELECT @bad = STRING_AGG(CONCAT(chk, N' = ', n), N'; ')
FROM (
    SELECT N'dim_product: noma''lum kategoriya yoki narx' AS chk, COUNT(*) AS n FROM dw.dim_product
        WHERE category = N'Unknown' OR price IS NULL OR cost IS NULL OR price <= 0 OR cost <= 0
    UNION ALL SELECT N'dim_product: takror ID', COUNT(*) - COUNT(DISTINCT product_id) FROM dw.dim_product
    UNION ALL SELECT N'dim_product: sotuvchisi yo''q', COUNT(*) FROM dw.dim_product p
        WHERE NOT EXISTS (SELECT 1 FROM dw.dim_seller s WHERE s.seller_id = p.seller_id)
    UNION ALL SELECT N'dim_customer: is_prime NULL', COUNT(*) FROM dw.dim_customer WHERE is_prime IS NULL
    UNION ALL SELECT N'fact_order_items: takror ID', COUNT(*) - COUNT(DISTINCT order_item_id) FROM dw.fact_order_items
    UNION ALL SELECT N'fact_order_items: line_total', COUNT(*) FROM dw.fact_order_items WHERE line_total IS NULL OR line_total <= 0
    UNION ALL SELECT N'fact_orders: mijozi yo''q', COUNT(*) FROM dw.fact_orders o
        WHERE NOT EXISTS (SELECT 1 FROM dw.dim_customer c WHERE c.customer_id = o.customer_id)
    UNION ALL SELECT N'fact_orders: sana dim_date da yo''q', COUNT(*) FROM dw.fact_orders o
        WHERE NOT EXISTS (SELECT 1 FROM dw.dim_date d WHERE d.[date] = o.order_date)
    UNION ALL SELECT N'fact_returns: refund', COUNT(*) FROM dw.fact_returns r
        JOIN dw.fact_order_items i ON i.order_item_id = r.order_item_id WHERE r.refund_amount > i.line_total
    UNION ALL SELECT N'fact_ad_spend: ad_month', COUNT(*) FROM dw.fact_ad_spend WHERE ad_month IS NULL
) t
WHERE n <> 0;

IF @bad IS NOT NULL
BEGIN
    SET @bad = CONCAT(N'Tozalash tekshiruvi o''tmadi: ', @bad);
    THROW 50001, @bad, 1;
END
PRINT N'Tozalash tekshiruvi: OK';
GO
