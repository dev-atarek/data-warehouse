/*
===============================================================================
 ddl_gold.sql  -  Gold layer: star schema as VIEWS
===============================================================================
 Purpose:
   The business-ready layer. No data is stored here: every object is a VIEW
   on top of the Silver tables, so Gold is always up to date after
   silver.load_silver runs.

   Star schema:
                       gold.dim_customer
                              |
     gold.dim_store  ---  gold.fact_sales  ---  gold.dim_product

   - Dimensions get a SURROGATE KEY (..._key): a new integer made inside the
     warehouse with ROW_NUMBER(), independent of the source system ids.
   - The fact connects to the dimensions with these surrogate keys only.
   - Key 0 is a special row: "Walk-in" customer and "Online Store".
   - The date table is built in Power BI, not here.

 Run:
   After the Silver layer is loaded. Running it again recreates the views.
===============================================================================
*/

USE NileVoltDWH;
GO

/*=============================================================================
  gold.dim_customer   (one row = a customer, CRM + ERP, + Walk-in row key 0)
  -----------------------------------------------------------------------------
  - The CRM is the master: every CRM customer appears, ERP is LEFT JOINed.
  - Join rule: crm.cst_key = erp.cid (both already cleaned in Silver).
  - Gender: CRM value; if it is 'n/a' use the ERP value.
  - Only the current version of each customer exists in Silver.
=============================================================================*/
CREATE OR ALTER VIEW gold.dim_customer AS
SELECT
    ROW_NUMBER() OVER (ORDER BY c.cst_id)              AS customer_key,
    c.cst_id                                           AS customer_id,
    c.cst_key                                          AS customer_key_text,
    c.first_name,
    c.last_name,
    CASE
        WHEN c.gender <> 'n/a' THEN c.gender           -- CRM is the master
        ELSE COALESCE(e.gender, 'n/a')                 -- fallback: ERP
    END                                                AS gender,
    e.bdate                                            AS birth_date,
    COALESCE(e.governorate, 'n/a')                     AS governorate,
    c.mobile,
    c.create_date
FROM silver.crm_customers AS c
LEFT JOIN silver.erp_cust_demo AS e
       ON c.cst_key = e.cid

UNION ALL

-- Key 0: store orders without a customer id are walk-in customers
SELECT
    0, NULL, 'n/a', 'Walk-in', 'Customer', 'n/a', NULL, 'n/a', 'n/a', NULL;
GO

/*=============================================================================
  gold.dim_product   (one row = a product with its CURRENT price)
  -----------------------------------------------------------------------------
  - Current price = the price period with prd_end_dt IS NULL (the last one).
  - launch_date   = the first start date of the product (its first price).
  - Category / subcategory / warranty come from erp_categories via cat_id.
=============================================================================*/
CREATE OR ALTER VIEW gold.dim_product AS
SELECT
    ROW_NUMBER() OVER (ORDER BY p.cat_id, p.prd_key)   AS product_key,
    p.prd_key                                          AS product_code,
    p.prd_name                                         AS product_name,
    p.brand,
    COALESCE(k.cat, 'n/a')                             AS category,
    COALESCE(k.subcat, 'n/a')                          AS subcategory,
    k.warranty_months,
    f.launch_date,
    p.prd_cost                                         AS current_cost,
    p.prd_price                                        AS current_price
FROM silver.crm_products AS p
LEFT JOIN silver.erp_categories AS k
       ON p.cat_id = k.id
CROSS APPLY (
    SELECT MIN(x.prd_start_dt) AS launch_date
    FROM silver.crm_products AS x
    WHERE x.prd_key = p.prd_key
) AS f
WHERE p.prd_end_dt IS NULL;   -- keep the current price period only
GO

/*=============================================================================
  gold.dim_store   (one row = a store, + Online Store row key 0)
=============================================================================*/
CREATE OR ALTER VIEW gold.dim_store AS
SELECT
    ROW_NUMBER() OVER (ORDER BY s.store_code)          AS store_key,
    s.store_code,
    s.store_name,
    s.governorate,
    s.store_type,
    s.open_date,
    s.is_active                                         AS active_flag
FROM silver.erp_stores AS s

UNION ALL

-- Key 0: online orders have no physical store
SELECT
    0, 'ONLINE', 'NileVolt Online Store', 'n/a', 'Online', NULL, 'Yes';
GO

/*=============================================================================
  gold.fact_sales   (one row = one product in an order)
  -----------------------------------------------------------------------------
  - Surrogate keys come from joining each dimension on its business key.
    No match -> key 0 (walk-in customer / online store).
  - cost_amount uses the cost VALID ON THE ORDER DATE:
      prd_start_dt <= order_date <= prd_end_dt   (end NULL = still valid)
  - sales_amount = qty x price (already enforced in Silver)
  - gross_profit = sales_amount - cost_amount
  - delivery_days = delivery_date - order_date (online orders only)
=============================================================================*/
CREATE OR ALTER VIEW gold.fact_sales AS
SELECT
    s.order_no,
    s.order_date,
    s.delivery_date,
    DATEDIFF(DAY, s.order_date, s.delivery_date)       AS delivery_days,
    COALESCE(dc.customer_key, 0)                       AS customer_key,
    dp.product_key,
    COALESCE(ds.store_key, 0)                          AS store_key,
    s.channel,
    s.payment,
    s.qty,
    s.price,
    s.sales                                            AS sales_amount,
    s.qty * ph.prd_cost                                AS cost_amount,
    s.sales - s.qty * ph.prd_cost                      AS gross_profit
FROM silver.crm_sales AS s
LEFT JOIN gold.dim_customer AS dc
       ON s.cst_id = dc.customer_id
LEFT JOIN gold.dim_product AS dp
       ON s.prd_key = dp.product_code
LEFT JOIN gold.dim_store AS ds
       ON s.store_code = ds.store_code
-- price history: the cost of the product on the order date
LEFT JOIN silver.crm_products AS ph
       ON  s.prd_key     = ph.prd_key
       AND s.order_date >= ph.prd_start_dt
       AND (ph.prd_end_dt IS NULL OR s.order_date <= ph.prd_end_dt);
GO
