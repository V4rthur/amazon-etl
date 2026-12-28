/* Amazon Marketplace Project — TZ DAN TASHQARI 2 SAHIFA: Data Quality va Advertising (faqat VIEW).
   Ishlatish: 01 -> 02 -> 03 -> 04 -> 05 tartibida, o'sha bazada. Qayta ishga tushirish xavfsiz. */

/* ===== Har bir jadval: xom va toza qatorlar soni ===== */
CREATE OR ALTER VIEW dw.v_quality_tables AS
SELECT N'sellers' AS table_name, (SELECT COUNT(*) FROM raw.sellers) AS raw_rows, (SELECT COUNT(*) FROM dw.dim_seller) AS clean_rows
UNION ALL SELECT N'customers',   (SELECT COUNT(*) FROM raw.customers),   (SELECT COUNT(*) FROM dw.dim_customer)
UNION ALL SELECT N'products',    (SELECT COUNT(*) FROM raw.products),    (SELECT COUNT(*) FROM dw.dim_product)
UNION ALL SELECT N'orders',      (SELECT COUNT(*) FROM raw.orders),      (SELECT COUNT(*) FROM dw.fact_orders)
UNION ALL SELECT N'order_items', (SELECT COUNT(*) FROM raw.order_items), (SELECT COUNT(*) FROM dw.fact_order_items)
UNION ALL SELECT N'payments',    (SELECT COUNT(*) FROM raw.payments),    (SELECT COUNT(*) FROM dw.fact_payments)
UNION ALL SELECT N'reviews',     (SELECT COUNT(*) FROM raw.reviews),     (SELECT COUNT(*) FROM dw.fact_reviews)
UNION ALL SELECT N'shipments',   (SELECT COUNT(*) FROM raw.shipments),   (SELECT COUNT(*) FROM dw.fact_shipments)
UNION ALL SELECT N'returns',     (SELECT COUNT(*) FROM raw.returns),     (SELECT COUNT(*) FROM dw.fact_returns)
UNION ALL SELECT N'inventory',   (SELECT COUNT(*) FROM raw.inventory),   (SELECT COUNT(*) FROM dw.fact_inventory)
UNION ALL SELECT N'ad_spend',    (SELECT COUNT(*) FROM raw.ad_spend),    (SELECT COUNT(*) FROM dw.fact_ad_spend);
GO

/* ===== Topilgan muammolar. action: Removed = qator chiqarildi, Fixed = qiymat tuzatildi, Flagged = belgilandi =====
   Removed: har bir qator faqat bitta (birinchi mos kelgan) sabab bilan sanaladi, shuning uchun yig'indi = xom - toza.
   Orphan = bog'langan yozuv raw da umuman yo'q; Linked to removed = u bor, lekin test/orphan sifatida chiqarilgan. */
CREATE OR ALTER VIEW dw.v_quality_issues AS
WITH removed AS (
    SELECT N'sellers' AS table_name, CASE WHEN m.raw_seller_id IS NULL THEN N'Test record' ELSE N'Duplicate' END AS issue
    FROM raw.sellers r LEFT JOIN dw.map_seller m ON m.raw_seller_id = r.seller_id
    WHERE m.raw_seller_id IS NULL OR m.seller_id <> r.seller_id
    UNION ALL
    SELECT N'customers', CASE WHEN m.raw_customer_id IS NULL THEN N'Test record' ELSE N'Duplicate' END
    FROM raw.customers r LEFT JOIN dw.map_customer m ON m.raw_customer_id = r.customer_id
    WHERE m.raw_customer_id IS NULL OR m.customer_id <> r.customer_id
    UNION ALL
    SELECT N'products', CASE WHEN s.seller_id IS NULL THEN N'Orphan' WHEN m.raw_product_id IS NULL THEN N'Linked to removed' ELSE N'Duplicate' END
    FROM raw.products r
    LEFT JOIN raw.sellers s    ON s.seller_id = r.seller_id
    LEFT JOIN dw.map_product m ON m.raw_product_id = r.product_id
    WHERE m.raw_product_id IS NULL OR m.product_id <> r.product_id
    UNION ALL
    SELECT N'orders', CASE WHEN c.customer_id IS NULL THEN N'Orphan' ELSE N'Linked to removed' END
    FROM raw.orders r LEFT JOIN raw.customers c ON c.customer_id = r.customer_id
    WHERE NOT EXISTS (SELECT 1 FROM dw.map_customer m WHERE m.raw_customer_id = r.customer_id)
    UNION ALL
    SELECT N'order_items', CASE WHEN o.order_id IS NULL OR p.product_id IS NULL THEN N'Orphan'
                                WHEN mc.raw_customer_id IS NULL OR mp.raw_product_id IS NULL THEN N'Linked to removed'
                                WHEN r.quantity > 0 THEN N'Duplicate' ELSE N'Invalid value' END
    FROM raw.order_items r
    LEFT JOIN raw.orders o        ON o.order_id = r.order_id
    LEFT JOIN raw.products p      ON p.product_id = r.product_id
    LEFT JOIN dw.map_customer mc  ON mc.raw_customer_id = o.customer_id
    LEFT JOIN dw.map_product mp   ON mp.raw_product_id = r.product_id
    WHERE NOT EXISTS (SELECT 1 FROM dw.fact_order_items f WHERE f.order_item_id = r.order_item_id)
    UNION ALL
    SELECT N'payments', CASE WHEN o.order_id IS NULL THEN N'Orphan' ELSE N'Linked to removed' END
    FROM raw.payments r LEFT JOIN raw.orders o ON o.order_id = r.order_id
    WHERE NOT EXISTS (SELECT 1 FROM dw.map_customer m WHERE m.raw_customer_id = o.customer_id)
    UNION ALL
    SELECT N'reviews', CASE WHEN p.product_id IS NULL OR c.customer_id IS NULL THEN N'Orphan'
                            WHEN mp.raw_product_id IS NULL OR mc.raw_customer_id IS NULL THEN N'Linked to removed'
                            WHEN r.rating BETWEEN 1 AND 5 THEN N'Duplicate' ELSE N'Invalid value' END
    FROM raw.reviews r
    LEFT JOIN raw.products p      ON p.product_id = r.product_id
    LEFT JOIN raw.customers c     ON c.customer_id = r.customer_id
    LEFT JOIN dw.map_product mp   ON mp.raw_product_id = r.product_id
    LEFT JOIN dw.map_customer mc  ON mc.raw_customer_id = r.customer_id
    LEFT JOIN dw.fact_reviews f   ON f.review_id = r.review_id
    WHERE f.review_id IS NULL
    UNION ALL
    SELECT N'shipments', CASE WHEN o.order_id IS NULL THEN N'Orphan' ELSE N'Linked to removed' END
    FROM raw.shipments r LEFT JOIN raw.orders o ON o.order_id = r.order_id
    WHERE NOT EXISTS (SELECT 1 FROM dw.map_customer m WHERE m.raw_customer_id = o.customer_id)
    UNION ALL
    SELECT N'returns', CASE WHEN i.order_item_id IS NULL THEN N'Orphan' WHEN fi.order_item_id IS NULL THEN N'Linked to removed' ELSE N'Duplicate' END
    FROM raw.returns r
    LEFT JOIN raw.order_items i      ON i.order_item_id = r.order_item_id
    LEFT JOIN dw.fact_order_items fi ON fi.order_item_id = r.order_item_id
    LEFT JOIN dw.fact_returns f      ON f.return_id = r.return_id
    WHERE f.return_id IS NULL
    UNION ALL
    SELECT N'inventory', CASE WHEN p.product_id IS NULL THEN N'Orphan' WHEN mp.raw_product_id IS NULL THEN N'Linked to removed' ELSE N'Duplicate' END
    FROM raw.inventory r
    LEFT JOIN raw.products p      ON p.product_id = r.product_id
    LEFT JOIN dw.map_product mp   ON mp.raw_product_id = r.product_id
    LEFT JOIN dw.fact_inventory f ON f.inventory_id = r.inventory_id
    WHERE f.inventory_id IS NULL
    UNION ALL
    SELECT N'ad_spend', CASE WHEN s.seller_id IS NULL THEN N'Orphan' ELSE N'Linked to removed' END
    FROM raw.ad_spend r LEFT JOIN raw.sellers s ON s.seller_id = r.seller_id
    WHERE NOT EXISTS (SELECT 1 FROM dw.map_seller m WHERE m.raw_seller_id = r.seller_id)
), changed AS (
    -- faqat toza modelda qolgan qatorlar; BIN2 = katta-kichik harf va bo'sh joy farqi ham hisoblanadi
    SELECT N'sellers' AS table_name, N'Status text standardised' AS issue, N'Fixed' AS action
    FROM raw.sellers r JOIN dw.dim_seller d ON d.seller_id = r.seller_id
    WHERE r.status IS NULL OR r.status + N'|' <> d.status + N'|' COLLATE Latin1_General_BIN2
    UNION ALL
    SELECT N'customers', N'Prime flag converted to 0/1', N'Fixed'
    FROM raw.customers r JOIN dw.dim_customer d ON d.customer_id = r.customer_id
    WHERE r.is_prime NOT IN (N'0', N'1')
    UNION ALL
    SELECT N'products', x.issue, N'Fixed'
    FROM raw.products r JOIN dw.dim_product d ON d.product_id = r.product_id
    CROSS APPLY (VALUES (CASE WHEN r.category + N'|' <> d.category + N'|' COLLATE Latin1_General_BIN2 THEN N'Category name standardised' END),
                        (CASE WHEN r.price > 0 THEN NULL ELSE N'Bad price set to category median' END),
                        (CASE WHEN r.cost  > 0 THEN NULL ELSE N'Bad cost set to category median' END)) x(issue)
    WHERE x.issue IS NOT NULL
    UNION ALL
    SELECT N'orders', x.issue, N'Fixed'
    FROM raw.orders r JOIN dw.fact_orders d ON d.order_id = r.order_id
    CROSS APPLY (VALUES (CASE WHEN r.status + N'|' <> d.status + N'|' COLLATE Latin1_General_BIN2 THEN N'Status text standardised' END),
                        (CASE WHEN r.order_total IS NULL OR ABS(r.order_total - d.order_total) > 0.01 THEN N'Order total recalculated' END)) x(issue)
    WHERE x.issue IS NOT NULL
    UNION ALL
    SELECT N'order_items', x.issue, N'Fixed'
    FROM raw.order_items r JOIN dw.fact_order_items d ON d.order_item_id = r.order_item_id
    CROSS APPLY (VALUES (CASE WHEN r.unit_price > 0 THEN NULL ELSE N'Bad unit price set to product price' END),
                        (CASE WHEN r.discount BETWEEN 0 AND 1 THEN NULL ELSE N'Invalid discount set to 0' END)) x(issue)
    WHERE x.issue IS NOT NULL
    UNION ALL
    SELECT N'payments', x.issue, x.action
    FROM raw.payments r JOIN dw.fact_payments d ON d.payment_id = r.payment_id
    CROSS APPLY (VALUES (CASE WHEN r.amount < 0 THEN N'Negative amount made positive' END, N'Fixed'),
                        (CASE WHEN d.is_double_charge = 1 THEN N'Double charge' END, N'Flagged')) x(issue, action)
    WHERE x.issue IS NOT NULL
    UNION ALL
    SELECT N'shipments', x.issue, N'Fixed'
    FROM raw.shipments r JOIN dw.fact_shipments d ON d.shipment_id = r.shipment_id
    CROSS APPLY (VALUES (CASE WHEN r.delivered_date < r.shipped_date THEN N'Delivered before shipped: date cleared' END),
                        (CASE WHEN r.carrier + N'|' <> d.carrier + N'|' COLLATE Latin1_General_BIN2 THEN N'Carrier name standardised' END)) x(issue)
    WHERE x.issue IS NOT NULL
    UNION ALL
    SELECT N'returns', N'Refund capped at item total', N'Fixed'
    FROM raw.returns r JOIN dw.fact_returns d ON d.return_id = r.return_id
    WHERE r.refund_amount > d.refund_amount
    UNION ALL
    SELECT N'inventory', x.issue, N'Fixed'
    FROM raw.inventory r JOIN dw.fact_inventory d ON d.inventory_id = r.inventory_id
    CROSS APPLY (VALUES (CASE WHEN r.on_hand < 0 THEN N'Negative stock set to 0' END),
                        (CASE WHEN r.reserved > d.reserved THEN N'Reserved capped at stock on hand' END)) x(issue)
    WHERE x.issue IS NOT NULL
    UNION ALL
    SELECT N'ad_spend', x.issue, x.action
    FROM raw.ad_spend r JOIN dw.fact_ad_spend d ON d.ad_id = r.ad_id
    CROSS APPLY (VALUES (CASE WHEN r.spend < 0 THEN N'Negative spend made positive' END, N'Fixed'),
                        (CASE WHEN r.clicks > r.impressions THEN N'Clicks capped at impressions' END, N'Fixed'),
                        (CASE WHEN r.ad_month LIKE N'%/%' THEN N'Date format standardised' END, N'Fixed'),
                        (CASE WHEN r.spend IS NULL THEN N'Missing spend left empty' END, N'Flagged')) x(issue, action)
    WHERE x.issue IS NOT NULL
)
SELECT table_name, issue, N'Removed' AS action, COUNT(*) AS row_count FROM removed GROUP BY table_name, issue
UNION ALL
SELECT table_name, issue, action, COUNT(*) FROM changed GROUP BY table_name, issue, action;
GO

/* ===== Reklama: sotuvchi kesimida, faqat reklama ma'lumoti bor yil(lar) =====
   Diqqat: attributed_sales reklama hisobotidan olingan va haqiqiy daromaddan katta bo'lishi mumkin. */
CREATE OR ALTER VIEW dw.v_ad_sellers AS
WITH ads AS (
    -- spend NULL qatorlar v_kpi dagi ROAS kabi tashlanadi
    SELECT seller_id, SUM(spend) AS ad_spend, SUM(attributed_sales) AS attributed_sales
    FROM dw.fact_ad_spend WHERE spend IS NOT NULL GROUP BY seller_id
), pr AS (
    SELECT seller_id, SUM(revenue) AS revenue, SUM(revenue - cogs - referral_fee - refunds) AS profit_before_ads
    FROM dw.v_profitability
    WHERE [year] IN (SELECT YEAR(ad_month) FROM dw.fact_ad_spend)
    GROUP BY seller_id
)
SELECT s.seller_id, s.seller_name,
       COALESCE(ads.ad_spend, 0) AS ad_spend,
       COALESCE(ads.attributed_sales, 0) AS attributed_sales,
       COALESCE(pr.revenue, 0) AS revenue,
       COALESCE(pr.profit_before_ads, 0) AS profit_before_ads,
       COALESCE(pr.profit_before_ads, 0) - COALESCE(ads.ad_spend, 0) AS profit_after_ads
FROM dw.dim_seller s
LEFT JOIN ads ON ads.seller_id = s.seller_id
LEFT JOIN pr  ON pr.seller_id = s.seller_id
WHERE ads.seller_id IS NOT NULL OR pr.seller_id IS NOT NULL;
GO

/* ===== Foyda ko'prigi (waterfall) qadamlari; summalarni Power BI dagi [Bridge Amount] hisoblaydi ===== */
CREATE OR ALTER VIEW dw.v_bridge_steps AS
SELECT step_no, step
FROM (VALUES (1, N'Net revenue'), (2, N'Product cost'), (3, N'Referral fee'), (4, N'Refunds'), (5, N'Ad spend')) v(step_no, step);
GO

/* ===== O'z-o'zini tekshirish ===== */
IF EXISTS (SELECT 1 FROM dw.v_quality_tables t
           LEFT JOIN (SELECT table_name, SUM(row_count) AS n FROM dw.v_quality_issues WHERE action = N'Removed' GROUP BY table_name) i
                  ON i.table_name = t.table_name
           WHERE t.raw_rows - t.clean_rows <> COALESCE(i.n, 0))
    THROW 50005, N'v_quality_issues: chiqarilgan qatorlar xom - toza farqiga teng emas', 1;
IF ABS((SELECT SUM(ad_spend) FROM dw.v_ad_sellers) - (SELECT SUM(spend) FROM dw.fact_ad_spend)) > 0.01
    THROW 50006, N'v_ad_sellers: reklama xarajati mos emas', 1;
IF ABS((SELECT SUM(revenue) FROM dw.v_ad_sellers)
     - (SELECT SUM(revenue) FROM dw.v_profitability WHERE [year] IN (SELECT YEAR(ad_month) FROM dw.fact_ad_spend))) > 0.01
    THROW 50007, N'v_ad_sellers: daromad mos emas', 1;
PRINT N'Qo''shimcha tekshiruv: OK';
GO
