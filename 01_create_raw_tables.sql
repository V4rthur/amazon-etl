/* Amazon Marketplace Project — RAW (staging) jadvallari.
   Maqsad: tozalanmagan (dirty) ma'lumotni saqlash. Tiplar ataylab keng/permissiv.
   Ishlatish: avval bazani tanlang (USE), so'ng 01 -> 02 tartibida ishga tushiring. */
IF SCHEMA_ID(N'raw') IS NULL EXEC(N'CREATE SCHEMA raw;');
GO

IF OBJECT_ID(N'raw.sellers',N'U') IS NOT NULL DROP TABLE raw.[sellers];
IF OBJECT_ID(N'raw.customers',N'U') IS NOT NULL DROP TABLE raw.[customers];
IF OBJECT_ID(N'raw.products',N'U') IS NOT NULL DROP TABLE raw.[products];
IF OBJECT_ID(N'raw.orders',N'U') IS NOT NULL DROP TABLE raw.[orders];
IF OBJECT_ID(N'raw.order_items',N'U') IS NOT NULL DROP TABLE raw.[order_items];
IF OBJECT_ID(N'raw.payments',N'U') IS NOT NULL DROP TABLE raw.[payments];
IF OBJECT_ID(N'raw.reviews',N'U') IS NOT NULL DROP TABLE raw.[reviews];
IF OBJECT_ID(N'raw.shipments',N'U') IS NOT NULL DROP TABLE raw.[shipments];
IF OBJECT_ID(N'raw.returns',N'U') IS NOT NULL DROP TABLE raw.[returns];
IF OBJECT_ID(N'raw.inventory',N'U') IS NOT NULL DROP TABLE raw.[inventory];
IF OBJECT_ID(N'raw.ad_spend',N'U') IS NOT NULL DROP TABLE raw.[ad_spend];
GO

CREATE TABLE raw.[sellers] (
  [seller_id] int NOT NULL PRIMARY KEY,
  [seller_name] nvarchar(200),
  [email] nvarchar(255),
  [country] nvarchar(50),
  [joined_date] date,
  [status] nvarchar(40),
  [business_type] nvarchar(40)
);
GO
CREATE TABLE raw.[customers] (
  [customer_id] int NOT NULL PRIMARY KEY,
  [full_name] nvarchar(200),
  [email] nvarchar(255),
  [city] nvarchar(100),
  [country] nvarchar(50),
  [signup_date] date,
  [is_prime] nvarchar(20)
);
GO
CREATE TABLE raw.[products] (
  [product_id] int NOT NULL PRIMARY KEY,
  [seller_id] int,
  [title] nvarchar(300),
  [category] nvarchar(80),
  [brand] nvarchar(80),
  [price] decimal(18,2),
  [cost] decimal(18,2),
  [list_date] date,
  [status] nvarchar(40)
);
GO
CREATE TABLE raw.[orders] (
  [order_id] int NOT NULL PRIMARY KEY,
  [customer_id] int,
  [order_ts] datetime2(0),
  [status] nvarchar(40),
  [channel] nvarchar(40),
  [order_total] decimal(18,2),
  [ship_country] nvarchar(50)
);
GO
CREATE TABLE raw.[order_items] (
  [order_item_id] int NOT NULL PRIMARY KEY,
  [order_id] int,
  [product_id] int,
  [quantity] int,
  [unit_price] decimal(18,2),
  [discount] decimal(9,4)
);
GO
CREATE TABLE raw.[payments] (
  [payment_id] int NOT NULL PRIMARY KEY,
  [order_id] int,
  [amount] decimal(18,2),
  [method] nvarchar(40),
  [paid_ts] datetime2(0),
  [status] nvarchar(40)
);
GO
CREATE TABLE raw.[reviews] (
  [review_id] int NOT NULL PRIMARY KEY,
  [product_id] int,
  [customer_id] int,
  [order_id] int,
  [rating] int,
  [review_ts] datetime2(0),
  [verified] nvarchar(10),
  [helpful_votes] int
);
GO
CREATE TABLE raw.[shipments] (
  [shipment_id] int NOT NULL PRIMARY KEY,
  [order_id] int,
  [carrier] nvarchar(50),
  [shipped_date] date,
  [delivered_date] date,
  [promised_date] date,
  [status] nvarchar(40),
  [warehouse] nvarchar(40)
);
GO
CREATE TABLE raw.[returns] (
  [return_id] int NOT NULL PRIMARY KEY,
  [order_item_id] int,
  [reason] nvarchar(80),
  [return_date] date,
  [refund_amount] decimal(18,2),
  [status] nvarchar(40),
  [item_condition] nvarchar(40)
);
GO
CREATE TABLE raw.[inventory] (
  [inventory_id] int NOT NULL PRIMARY KEY,
  [product_id] int,
  [warehouse] nvarchar(40),
  [on_hand] int,
  [reserved] int,
  [reorder_point] int,
  [last_restock_date] date
);
GO
CREATE TABLE raw.[ad_spend] (
  [ad_id] int NOT NULL PRIMARY KEY,
  [seller_id] int,
  [ad_month] nvarchar(20),
  [campaign] nvarchar(60),
  [impressions] int,
  [clicks] int,
  [spend] decimal(18,2),
  [attributed_sales] decimal(18,2)
);
GO