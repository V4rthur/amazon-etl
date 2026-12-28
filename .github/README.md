# Amazon Marketplace: data cleaning and dashboard

Raw marketplace data (11 tables, about 11,400 rows) cleaned in T-SQL, modelled as a star schema, and shown in a 7-page Power BI dashboard that reads live from SQL Server.

The data is a practice set for 2024 and 2025, made dirty on purpose: duplicates, missing values, orphan rows, test records and impossible numbers.

![Executive Overview page](../images/executive-overview.png)

## Main findings

- **Advertising wiped out the profit.** The marketplace earned 616K before ads and lost 12K after them. Each 1 spent on ads returned 3.18 in sales, but breaking even needs 5.18.
- **41 of 44 sellers lost money** after paying for ads in 2025.
- **3 sellers are flagged as suspicious.** None of their reviews are linked to an order, and 59% of the items they sell are returned, against 8% for other sellers.
- **333 of 338 products are overstocked**, while 29 stock lines are below their reorder point.
- **3 of the top 10 sellers are suspended**, so the ranking should not be used without the seller's status.

Ad spend is recorded for 2025 only, so profit in 2024 and 2025 is not directly comparable.

![Profitability page](../images/profitability.png)

## Dashboard pages

| Page | What it shows |
|---|---|
| Executive Overview | Revenue, profit, margin, orders and return on ad spend, by month and category |
| Fraud Detection | Fraud score per seller, review signals and payments charged twice |
| Seller Ranking | Sellers scored on revenue, rating, delivery and returns |
| Profitability | How revenue shrinks to net profit, by category and seller |
| Inventory | Stock value, overstock, reorders and stockouts |
| Data Quality | What the cleaning removed and corrected |
| Advertising | Return on ad spend against the break-even point |

The headline on each page is a DAX measure, so it changes with the filters.

## How it works

```
raw tables  ->  cleaning views (dw.dim_*, dw.fact_*)  ->  analysis views (dw.v_*)  ->  Power BI (DirectQuery)
```

| File | Purpose |
|---|---|
| `01_create_raw_tables.sql` | Creates the 11 raw tables |
| `02_insert_raw_data.sql` | Loads the raw data |
| `03_clean_views.sql` | Cleans the data and builds 4 dimensions and 8 fact views |
| `04_analysis_views.sql` | Fraud, ranking, profitability, inventory and KPI views |
| `05_extra_views.sql` | Data quality and advertising views, plus the steps of the profit chart |
| `AmazonETL_dashboard.pbix` | The Power BI report |

Raw tables are never changed. Cleaning removed 115 rows (1.0%) and corrected 615 values. Scripts 03 to 05 end with checks that stop with an error if the totals do not match. Comments in the SQL are in Uzbek.

## Run it yourself

You need SQL Server 2017 or later and Power BI Desktop on Windows.

1. Create the database and run the scripts in order:

   ```powershell
   sqlcmd -S localhost -E -C -b -Q "CREATE DATABASE AmazonETL"
   Get-ChildItem 0*.sql | Sort-Object Name | ForEach-Object { sqlcmd -S localhost -E -C -b -f 65001 -d AmazonETL -i $_.Name }
   ```

2. Open `AmazonETL_dashboard.pbix`. It connects to `localhost` and the database `AmazonETL` with your Windows account. If your server has another name, change it under **Transform data > Data source settings**.

In Power BI Desktop, hold Ctrl and click to use the menu at the top.

## Rules behind the numbers

- **Revenue** leaves out cancelled orders (283 of them).
- **Net profit** is revenue minus product cost, a 15% referral fee, approved refunds and ad spend.
- **Fraud score** (0 to 100): reviews without an order 40, unusually high rating 20, return rate 40. Sellers with 60 or more are flagged. A flag is a reason to investigate, not proof of fraud.
- **Seller score** (0 to 100): revenue 40, rating 25, on-time delivery 20, low returns 15. Flagged sellers are left out.
- **Overstocked** means more than 180 days of stock at the past year's sales rate, or stock with no sales.
- **Return on ad spend** is probably overstated: sales credited to ads are higher than total net revenue.
