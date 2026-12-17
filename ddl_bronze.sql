/*
===============================================================================
 ddl_bronze.sql  -  Bronze layer tables
===============================================================================
 Purpose:
   One table per source file. The Bronze layer is a raw copy of the files,
   so EVERY column is text (NVARCHAR). No cleaning and no type conversion
   happen here: if a value is dirty, it stays dirty until the Silver layer.

 Run:
   After init_database.sql. Running it again drops and recreates the tables.
===============================================================================
*/

USE NileVoltDWH;
GO

-------------------------------------------------------------------------------
-- CRM source
-------------------------------------------------------------------------------
IF OBJECT_ID('bronze.crm_customers', 'U') IS NOT NULL
    DROP TABLE bronze.crm_customers;
GO
CREATE TABLE bronze.crm_customers (
    cst_id       NVARCHAR(50),
    cst_key      NVARCHAR(50),
    first_name   NVARCHAR(100),
    last_name    NVARCHAR(100),
    gender       NVARCHAR(50),
    mobile       NVARCHAR(50),
    create_date  NVARCHAR(50)
);
GO

IF OBJECT_ID('bronze.crm_products', 'U') IS NOT NULL
    DROP TABLE bronze.crm_products;
GO
CREATE TABLE bronze.crm_products (
    prd_id     NVARCHAR(50),
    prd_key    NVARCHAR(50),
    prd_name   NVARCHAR(200),
    brand      NVARCHAR(100),
    prd_cost   NVARCHAR(50),
    prd_price  NVARCHAR(50),
    start_dt   NVARCHAR(50),
    end_dt     NVARCHAR(50)
);
GO

IF OBJECT_ID('bronze.crm_sales', 'U') IS NOT NULL
    DROP TABLE bronze.crm_sales;
GO
CREATE TABLE bronze.crm_sales (
    order_no       NVARCHAR(50),
    order_date     NVARCHAR(50),
    delivery_date  NVARCHAR(50),
    channel        NVARCHAR(50),
    store_code     NVARCHAR(50),
    cst_id         NVARCHAR(50),
    prd_key        NVARCHAR(50),
    qty            NVARCHAR(50),
    price          NVARCHAR(50),
    sales          NVARCHAR(50),
    payment        NVARCHAR(50)
);
GO

-------------------------------------------------------------------------------
-- ERP source
-------------------------------------------------------------------------------
IF OBJECT_ID('bronze.erp_cust_demo', 'U') IS NOT NULL
    DROP TABLE bronze.erp_cust_demo;
GO
CREATE TABLE bronze.erp_cust_demo (
    cid          NVARCHAR(50),
    bdate        NVARCHAR(50),
    gender       NVARCHAR(50),
    governorate  NVARCHAR(100)
);
GO

IF OBJECT_ID('bronze.erp_stores', 'U') IS NOT NULL
    DROP TABLE bronze.erp_stores;
GO
CREATE TABLE bronze.erp_stores (
    store_code   NVARCHAR(50),
    store_name   NVARCHAR(200),
    governorate  NVARCHAR(100),
    store_type   NVARCHAR(50),
    open_date    NVARCHAR(50),
    is_active    NVARCHAR(50)
);
GO

IF OBJECT_ID('bronze.erp_categories', 'U') IS NOT NULL
    DROP TABLE bronze.erp_categories;
GO
CREATE TABLE bronze.erp_categories (
    id        NVARCHAR(50),
    cat       NVARCHAR(100),
    subcat    NVARCHAR(100),
    warranty  NVARCHAR(50)
);
GO
