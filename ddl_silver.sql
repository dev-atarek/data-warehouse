/*
===============================================================================
 ddl_silver.sql  -  Silver layer tables
===============================================================================
 Purpose:
   One clean table per source file, now with the CORRECT data types
   (INT, DECIMAL, DATE ...) instead of text.

 Run:
   After ddl_bronze.sql. Running it again drops and recreates the tables.
===============================================================================
*/

USE NileVoltDWH;
GO

-------------------------------------------------------------------------------
-- CRM source
-------------------------------------------------------------------------------

-- One row = the CURRENT version of a customer (latest create_date)
IF OBJECT_ID('silver.crm_customers', 'U') IS NOT NULL
    DROP TABLE silver.crm_customers;
GO
CREATE TABLE silver.crm_customers (
    cst_id           INT,
    cst_key          NVARCHAR(20),
    first_name       NVARCHAR(50),
    last_name        NVARCHAR(50),
    gender           NVARCHAR(10),     -- Male / Female / n/a
    mobile           NVARCHAR(20),     -- 11 digits, 01XXXXXXXXX
    create_date      DATE
);
GO

-- One row = a product in one price period (the full price history is kept)
IF OBJECT_ID('silver.crm_products', 'U') IS NOT NULL
    DROP TABLE silver.crm_products;
GO
CREATE TABLE silver.crm_products (
    prd_id           INT,
    cat_id           NVARCHAR(10),     -- e.g. MOB_SM  (joins erp_categories.id)
    prd_key          NVARCHAR(30),     -- e.g. SAM-A55 (joins crm_sales.prd_key)
    prd_name         NVARCHAR(100),
    brand            NVARCHAR(50),
    prd_cost         DECIMAL(12,2),
    prd_price        DECIMAL(12,2),
    prd_start_dt     DATE,
    prd_end_dt       DATE              -- NULL = current price
);
GO

-- One row = one product in an order
IF OBJECT_ID('silver.crm_sales', 'U') IS NOT NULL
    DROP TABLE silver.crm_sales;
GO
CREATE TABLE silver.crm_sales (
    order_no         NVARCHAR(20),
    order_date       DATE,
    delivery_date    DATE,             -- online orders only, NULL = unknown
    channel          NVARCHAR(10),     -- Store / Online
    store_code       NVARCHAR(10),     -- NV-01 ... NV-12, NULL for online
    cst_id           INT,              -- NULL = walk-in customer
    prd_key          NVARCHAR(30),
    qty              INT,
    price            DECIMAL(12,2),
    sales            DECIMAL(12,2),
    payment          NVARCHAR(20)      -- Cash / Card / InstaPay / Installments
);
GO

-------------------------------------------------------------------------------
-- ERP source
-------------------------------------------------------------------------------
IF OBJECT_ID('silver.erp_cust_demo', 'U') IS NOT NULL
    DROP TABLE silver.erp_cust_demo;
GO
CREATE TABLE silver.erp_cust_demo (
    cid              NVARCHAR(20),     -- written like crm_customers.cst_key
    bdate            DATE,             -- NULL = unknown
    gender           NVARCHAR(10),     -- Male / Female / n/a
    governorate      NVARCHAR(50)
);
GO

IF OBJECT_ID('silver.erp_stores', 'U') IS NOT NULL
    DROP TABLE silver.erp_stores;
GO
CREATE TABLE silver.erp_stores (
    store_code       NVARCHAR(10),
    store_name       NVARCHAR(100),
    governorate      NVARCHAR(50),
    store_type       NVARCHAR(20),     -- Mall / Street / Megastore
    open_date        DATE,
    is_active        NVARCHAR(3)       -- Yes / No
);
GO

IF OBJECT_ID('silver.erp_categories', 'U') IS NOT NULL
    DROP TABLE silver.erp_categories;
GO
CREATE TABLE silver.erp_categories (
    id               NVARCHAR(10),
    cat              NVARCHAR(50),
    subcat           NVARCHAR(50),
    warranty_months  INT
);
GO
