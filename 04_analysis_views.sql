/* Amazon Marketplace Project — 4 TA VAZIFA BO'YICHA TAHLIL (dw sxemasi, faqat VIEW).
   Ishlatish: 01 -> 02 -> 03 -> 04 tartibida, o'sha bazada. Qayta ishga tushirish xavfsiz.

   Umumiy qoidalar:
   - Cancelled buyurtmalar daromad, foyda va reytingga KIRMAYDI (faqat dw.v_sales da filtrlanadi).
   - Refund xarajati: faqat approved qaytarishlar. Qaytarish darajasi: barcha statuslar. */

/* ===== Asos: bekor qilinmagan sotuv qatorlari ===== */
CREATE OR ALTER VIEW dw.v_sales AS
SELECT i.order_item_id, i.order_id, i.product_id, i.seller_id, i.customer_id, p.category,
       i.order_date, i.order_status, i.quantity,
       i.line_total AS revenue,
       i.line_cost  AS cogs,
       CAST(i.line_total * 0.15 AS decimal(18,2)) AS referral_fee,
       -- bitta qatorga bir nechta qaytarish bo'lsa ham refund qator summasidan oshmaydi
       CASE WHEN r.refund > i.line_total THEN i.line_total ELSE COALESCE(r.refund, 0) END AS refund,
       CASE WHEN r.order_item_id IS NULL THEN 0 ELSE 1 END AS is_returned
FROM dw.fact_order_items i
JOIN dw.dim_product p ON p.product_id = i.product_id
-- raw.returns ataylab: dw.fact_returns ichida fact_order_items qayta hisoblanadi va so'rov 25 soniyaga cho'ziladi
LEFT JOIN (SELECT order_item_id, SUM(CASE WHEN LOWER(TRIM(status)) = N'approved' THEN refund_amount ELSE 0 END) AS refund
           FROM (SELECT DISTINCT order_item_id, reason, return_date, refund_amount, status FROM raw.returns) d
           GROUP BY order_item_id) r ON r.order_item_id = i.order_item_id
WHERE i.order_status <> N'cancelled';
GO

/* ===== 1. Fraud Detection =====
   Ball (0-100): buyurtmasiz sharhlar ulushi 40 + reyting (4.0 -> 5.0) 20 + qaytarish darajasi (0 -> 30%) 40.
   Chegara: 60. */
CREATE OR ALTER VIEW dw.v_fraud_sellers AS
WITH rv AS (
    SELECT seller_id, COUNT(*) AS reviews, AVG(1.0 * rating) AS avg_rating,
           AVG(CASE WHEN order_id IS NULL THEN 1.0 ELSE 0 END) AS no_order_review_share,
           AVG(CASE WHEN is_verified = 0  THEN 1.0 ELSE 0 END) AS unverified_share
    FROM dw.fact_reviews GROUP BY seller_id
), sl AS (
    SELECT seller_id, SUM(revenue) AS revenue, AVG(1.0 * is_returned) AS return_rate
    FROM dw.v_sales GROUP BY seller_id
), sc AS (
    SELECT s.seller_id, s.seller_name, s.status,
           COALESCE(rv.reviews, 0) AS reviews, rv.avg_rating, rv.no_order_review_share, rv.unverified_share,
           sl.return_rate, COALESCE(sl.revenue, 0) AS revenue,
           CAST(40 * COALESCE(rv.no_order_review_share, 0)
              + 20 * CASE WHEN rv.avg_rating > 4 THEN rv.avg_rating - 4 ELSE 0 END
              + 40 * CASE WHEN sl.return_rate >= 0.30 THEN 1 ELSE COALESCE(sl.return_rate, 0) / 0.30 END
              AS decimal(5,1)) AS fraud_score
    FROM dw.dim_seller s
    LEFT JOIN rv ON rv.seller_id = s.seller_id
    LEFT JOIN sl ON sl.seller_id = s.seller_id
)
SELECT *, CAST(CASE WHEN fraud_score >= 60 THEN 1 ELSE 0 END AS bit) AS is_suspicious
FROM sc;
GO

/* ===== 2. Seller Ranking =====
   Vaznlar: daromad 40 (eng kattasiga nisbatan), reyting 25, o'z vaqtida yetkazish 20, past qaytarish 15.
   Shubhali sotuvchilar chiqarilgan. Buyurtma jo'natmasi undagi har bir sotuvchiga hisoblanadi. */
CREATE OR ALTER VIEW dw.v_seller_ranking AS
WITH ot AS (
    SELECT x.seller_id, AVG(1.0 * CAST(sh.is_on_time AS int)) AS on_time_rate
    FROM (SELECT DISTINCT order_id, seller_id FROM dw.v_sales) x
    JOIN dw.fact_shipments sh ON sh.order_id = x.order_id
    GROUP BY x.seller_id
), pts AS (
    SELECT f.seller_id, f.seller_name, f.status, f.revenue, f.avg_rating, ot.on_time_rate, f.return_rate,
           CAST(40 * f.revenue / MAX(f.revenue) OVER () AS decimal(5,1)) AS revenue_points,
           CAST(25 * COALESCE((f.avg_rating - 1) / 4, 0) AS decimal(5,1)) AS rating_points,
           CAST(20 * COALESCE(ot.on_time_rate, 0) AS decimal(5,1)) AS on_time_points,
           CAST(15 * (1 - COALESCE(f.return_rate, 0)) AS decimal(5,1)) AS return_points
    FROM dw.v_fraud_sellers f
    LEFT JOIN ot ON ot.seller_id = f.seller_id
    WHERE f.is_suspicious = 0 AND f.revenue > 0
), tot AS (
    SELECT *, revenue_points + rating_points + on_time_points + return_points AS score FROM pts
)
SELECT RANK() OVER (ORDER BY score DESC, revenue DESC) AS seller_rank, *,
       CASE WHEN score >= 65 THEN N'Gold' WHEN score >= 55 THEN N'Silver' ELSE N'Bronze' END AS tier
FROM tot;
GO

/* ===== 3. Profitability =====
   Grain: sotuvchi x kategoriya x yil. Reklama faqat 2025 yilda bor, shuning uchun yil bo'yicha ajratilgan.
   Reklama sotuvchi darajasida beriladi: kategoriyalarga shu yilgi daromad ulushi bo'yicha taqsimlanadi. */
CREATE OR ALTER VIEW dw.v_profitability AS
WITH s AS (
    SELECT seller_id, category, YEAR(order_date) AS [year],
           SUM(revenue) AS revenue, SUM(cogs) AS cogs, SUM(referral_fee) AS referral_fee, SUM(refund) AS refunds
    FROM dw.v_sales GROUP BY seller_id, category, YEAR(order_date)
), a AS (
    SELECT seller_id, YEAR(ad_month) AS [year], SUM(spend) AS spend
    FROM dw.fact_ad_spend GROUP BY seller_id, YEAR(ad_month)
), j AS (
    SELECT s.*, CAST(COALESCE(a.spend, 0) * s.revenue
                     / SUM(s.revenue) OVER (PARTITION BY s.seller_id, s.[year]) AS decimal(18,2)) AS ad_spend
    FROM s LEFT JOIN a ON a.seller_id = s.seller_id AND a.[year] = s.[year]
)
SELECT *, revenue - cogs - referral_fee - refunds - ad_spend AS net_profit
FROM j;
GO

/* ===== 4. Inventory =====
   Ombor kesimi: zaxira qiymati, stockout, qayta buyurtma. reorder_point NULL bo'lsa needs_reorder = 0. */
CREATE OR ALTER VIEW dw.v_inventory_stock AS
SELECT i.product_id, i.warehouse, i.on_hand, i.reserved, i.reorder_point,
       CAST(i.on_hand * p.cost AS decimal(18,2)) AS stock_value,
       CASE WHEN i.on_hand = 0 THEN 1 ELSE 0 END AS is_stockout,
       CASE WHEN i.on_hand < i.reorder_point THEN 1 ELSE 0 END AS needs_reorder
FROM (SELECT product_id, warehouse, SUM(on_hand) AS on_hand, SUM(reserved) AS reserved, MAX(reorder_point) AS reorder_point
      FROM dw.fact_inventory GROUP BY product_id, warehouse) i
JOIN dw.dim_product p ON p.product_id = i.product_id;
GO

/* Mahsulot kesimi. Sotuv tezligi: oxirgi buyurtma sanasigacha bo'lgan 365 kun.
   DIO = on_hand / kunlik sotuv; sotuvsiz mahsulotda NULL, lekin qoldig'i bo'lsa ortiqcha zaxira.
   Sell-through = sotilgan / (sotilgan + qoldiq). */
CREATE OR ALTER VIEW dw.v_inventory_product AS
WITH st AS (
    SELECT product_id, SUM(on_hand) AS on_hand, SUM(stock_value) AS stock_value
    FROM dw.v_inventory_stock GROUP BY product_id
), sold AS (
    SELECT product_id, SUM(quantity) AS units_365d
    FROM dw.v_sales
    WHERE order_date > DATEADD(DAY, -365, (SELECT MAX(order_date) FROM dw.fact_orders))
    GROUP BY product_id
), x AS (
    SELECT p.product_id, p.seller_id, p.title, p.category, st.on_hand, st.stock_value,
           COALESCE(sold.units_365d, 0) AS units_365d,
           CAST(st.on_hand * 365.0 / NULLIF(sold.units_365d, 0) AS decimal(12,1)) AS dio_days,
           CAST(1.0 * COALESCE(sold.units_365d, 0)
                / NULLIF(COALESCE(sold.units_365d, 0) + st.on_hand, 0) AS decimal(9,4)) AS sell_through
    FROM st
    JOIN dw.dim_product p ON p.product_id = st.product_id
    LEFT JOIN sold ON sold.product_id = st.product_id
)
SELECT *, CASE WHEN dio_days > 180 OR (units_365d = 0 AND on_hand > 0) THEN 1 ELSE 0 END AS is_overstock
FROM x;
GO

/* ===== KPI: etalon bilan solishtirish uchun ===== */
CREATE OR ALTER VIEW dw.v_kpi AS
WITH s AS (
    SELECT SUM(revenue) AS rev, SUM(cogs) AS cogs, COUNT(DISTINCT order_id) AS orders FROM dw.v_sales
), a AS (
    -- spend NULL bo'lgan qator ROAS ni sun'iy oshirmasligi uchun tashlanadi
    SELECT SUM(attributed_sales) AS sales, SUM(spend) AS spend FROM dw.fact_ad_spend WHERE spend IS NOT NULL
), k AS (
    SELECT 1 AS sort_no, N'Net Revenue' AS kpi, CAST(rev AS decimal(18,4)) AS value FROM s
    UNION ALL SELECT 2, N'Net Profit', SUM(net_profit) FROM dw.v_profitability
    UNION ALL SELECT 3, N'Gross Margin %', 100.0 * (rev - cogs) / rev FROM s
    UNION ALL SELECT 4, N'Orders', orders FROM s
    UNION ALL SELECT 5, N'AOV', rev / orders FROM s
    UNION ALL SELECT 6, N'ROAS', sales / spend FROM a
    UNION ALL SELECT 7, N'Suspicious Sellers', COUNT(*) FROM dw.v_fraud_sellers WHERE is_suspicious = 1
    UNION ALL SELECT 8, N'Suspicious Sellers Revenue', SUM(revenue) FROM dw.v_fraud_sellers WHERE is_suspicious = 1
    UNION ALL SELECT 9, N'Double Charges', COUNT(*) FROM dw.fact_payments WHERE is_double_charge = 1
    UNION ALL SELECT 10, N'Double Charge Amount', SUM(amount) FROM dw.fact_payments WHERE is_double_charge = 1
    UNION ALL SELECT 11, N'Inventory Value', SUM(stock_value) FROM dw.v_inventory_stock
    UNION ALL SELECT 12, N'Stockouts (product x warehouse)', SUM(is_stockout) FROM dw.v_inventory_stock
    UNION ALL SELECT 13, N'Needs Reorder (product x warehouse)', SUM(needs_reorder) FROM dw.v_inventory_stock
    UNION ALL SELECT 14, N'Overstocked Products', SUM(is_overstock) FROM dw.v_inventory_product
)
SELECT sort_no, kpi, CAST(value AS decimal(18,2)) AS value FROM k;
GO

/* ===== O'z-o'zini tekshirish: JOIN lar pulni ko'paytirmagan yoki yo'qotmaganini tasdiqlaydi ===== */
IF ABS((SELECT SUM(revenue) FROM dw.v_profitability)
     - (SELECT SUM(line_total) FROM dw.fact_order_items WHERE order_status <> N'cancelled')) > 0.01
    THROW 50002, N'v_profitability: daromad fact_order_items bilan mos emas', 1;
-- yaxlitlash uchun 5 birlik ruxsat etiladi
IF ABS((SELECT SUM(ad_spend) FROM dw.v_profitability) - (SELECT SUM(spend) FROM dw.fact_ad_spend)) > 5
    THROW 50003, N'v_profitability: reklama xarajati to''liq taqsimlanmagan', 1;
IF (SELECT SUM(on_hand) FROM dw.v_inventory_product) <> (SELECT SUM(on_hand) FROM dw.fact_inventory)
    THROW 50004, N'v_inventory_product: qoldiq fact_inventory bilan mos emas', 1;
PRINT N'Tahlil tekshiruvi: OK';
GO

SELECT kpi, value FROM dw.v_kpi ORDER BY sort_no;
GO
