/*
===============================================================================
 proc_load_silver.sql  -  Helper function + stored procedure silver.load_silver
===============================================================================
 Purpose:
   Reads the Bronze tables, cleans and standardises the data, converts every
   column to its correct data type and loads the Silver tables.
   Load type: FULL LOAD -> TRUNCATE the table, then INSERT ... SELECT.
   Every cleaning rule is written as a comment next to the code that applies it.
   Prints the load time of every table; errors are caught by TRY...CATCH.

 Contents:
   1. silver.fn_clean_governorate  (helper function, used for customers + stores)
   2. silver.load_silver           (the load procedure)

 Usage:
   EXEC silver.load_silver;
===============================================================================
*/

USE NileVoltDWH;
GO

/*=============================================================================
  1. Helper function: silver.fn_clean_governorate
  -----------------------------------------------------------------------------
  The same governorate is written in many ways in erp_cust_demo AND in
  erp_stores (e.g. Cairo / cairo / El Cairo / CAIRO). One function keeps the
  rule in a single place, so both tables are cleaned in exactly the same way.

  Steps:
   - TRIM + UPPER                 -> ignore spaces and upper/lower case
   - '-' becomes a space          -> Port-Said = Port Said
   - remove the prefix 'EL '      -> El Giza = Giza
   - map the remaining spellings to ONE standard English name
   - anything unknown or empty    -> 'n/a'
  Note: Hurghada is a city in the Red Sea governorate, so it maps to Red Sea.
=============================================================================*/
CREATE OR ALTER FUNCTION silver.fn_clean_governorate (@value NVARCHAR(100))
RETURNS NVARCHAR(50)
AS
BEGIN
    DECLARE @v NVARCHAR(100) = REPLACE(UPPER(TRIM(@value)), '-', ' ');

    IF LEFT(@v, 3) = 'EL '
        SET @v = SUBSTRING(@v, 4, 100);

    RETURN CASE
        WHEN @v = 'CAIRO'                                   THEN 'Cairo'
        WHEN @v IN ('ALEX', 'ALEXANDRIA')                   THEN 'Alexandria'
        WHEN @v = 'GIZA'                                    THEN 'Giza'
        WHEN @v IN ('DAKAHLIA', 'DAKAHLEYA')                THEN 'Dakahlia'
        WHEN @v IN ('GHARBIA', 'GHARBEYA')                  THEN 'Gharbia'
        WHEN @v IN ('SHARQIA', 'SHARKIA')                   THEN 'Sharqia'
        WHEN @v IN ('QALYUBIA', 'KALYUBIA', 'QALIUBIYA')    THEN 'Qalyubia'
        WHEN @v IN ('ASSIUT', 'ASYUT')                      THEN 'Assiut'
        WHEN @v IN ('PORT SAID', 'PORTSAID')                THEN 'Port Said'
        WHEN @v IN ('RED SEA', 'HURGHADA')                  THEN 'Red Sea'
        ELSE 'n/a'
    END;
END;
GO

/*=============================================================================
  2. Procedure: silver.load_silver
=============================================================================*/
CREATE OR ALTER PROCEDURE silver.load_silver
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @batch_start DATETIME2 = SYSDATETIME(),
            @start       DATETIME2;

    BEGIN TRY
        PRINT '=================================================';
        PRINT 'Loading Silver layer';
        PRINT '=================================================';

        /*---------------------------------------------------------------------
          silver.crm_customers
        ---------------------------------------------------------------------*/
        SET @start = SYSDATETIME();
        TRUNCATE TABLE silver.crm_customers;

        INSERT INTO silver.crm_customers
            (cst_id, cst_key, first_name, last_name, gender, mobile, create_date)
        SELECT cst_id, cst_key, first_name, last_name, gender, mobile, create_date
        FROM (
            SELECT
                TRY_CAST(TRIM(c.cst_id) AS INT)            AS cst_id,
                UPPER(TRIM(c.cst_key))                     AS cst_key,
                -- RULE C1: remove leading/trailing spaces from names
                TRIM(c.first_name)                         AS first_name,
                TRIM(c.last_name)                          AS last_name,
                -- RULE C2: gender has 4 spellings (M, Male, F, Female);
                --          empty and 'n/a' mean unknown -> 'n/a'
                CASE UPPER(TRIM(c.gender))
                    WHEN 'M'      THEN 'Male'
                    WHEN 'MALE'   THEN 'Male'
                    WHEN 'F'      THEN 'Female'
                    WHEN 'FEMALE' THEN 'Female'
                    ELSE 'n/a'
                END                                        AS gender,
                -- RULE C3: mobile numbers come in 6 formats:
                --   01012345678 | 1012345678 | 010-1234-5678 | 010 1234 5678
                --   +201012345678 | 00201012345678
                --   Keep digits only, then rewrite as the local 11-digit
                --   format 01XXXXXXXXX. Anything else -> 'n/a'.
                CASE
                    WHEN LEN(m.digits) = 14 AND LEFT(m.digits, 4) = '0020' THEN '0' + RIGHT(m.digits, 10)
                    WHEN LEN(m.digits) = 12 AND LEFT(m.digits, 2) = '20'   THEN '0' + RIGHT(m.digits, 10)
                    WHEN LEN(m.digits) = 11 AND LEFT(m.digits, 2) = '01'   THEN m.digits
                    WHEN LEN(m.digits) = 10 AND LEFT(m.digits, 1) = '1'    THEN '0' + m.digits
                    ELSE 'n/a'
                END                                        AS mobile,
                -- RULE C4: create_date text 'YYYY-MM-DD' -> DATE (style 23)
                TRY_CONVERT(DATE, TRIM(c.create_date), 23) AS create_date,
                -- RULE C5: a customer can appear more than once (one row per
                --          profile version). Number the versions of each
                --          customer, newest first; only rn = 1 is kept.
                ROW_NUMBER() OVER (
                    PARTITION BY TRIM(c.cst_id)
                    ORDER BY TRY_CONVERT(DATE, TRIM(c.create_date), 23) DESC
                )                                          AS rn
            FROM bronze.crm_customers AS c
            -- the separators space, '-' and '+' are removed to get the digits
            CROSS APPLY (
                SELECT REPLACE(REPLACE(REPLACE(TRIM(c.mobile), ' ', ''), '-', ''), '+', '') AS digits
            ) AS m
            -- RULE C6: drop empty rows (no customer id)
            WHERE NULLIF(TRIM(c.cst_id), '') IS NOT NULL
        ) AS t
        WHERE rn = 1;   -- keep only the current version (latest create_date)

        PRINT '>> silver.crm_customers  : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        /*---------------------------------------------------------------------
          silver.crm_products
        ---------------------------------------------------------------------*/
        SET @start = SYSDATETIME();
        TRUNCATE TABLE silver.crm_products;

        WITH dedup AS (
            -- RULE P1: some rows are repeated exactly. A product cannot have
            --          two prices starting on the same day, so keep one row
            --          per (product key, start date).
            SELECT *,
                   ROW_NUMBER() OVER (
                       PARTITION BY TRIM(prd_key), TRIM(start_dt)
                       ORDER BY TRY_CAST(prd_id AS INT)
                   ) AS rn
            FROM bronze.crm_products
        )
        INSERT INTO silver.crm_products
            (prd_id, cat_id, prd_key, prd_name, brand,
             prd_cost, prd_price, prd_start_dt, prd_end_dt)
        SELECT
            TRY_CAST(TRIM(prd_id) AS INT)                        AS prd_id,
            -- RULE P2: PRD_KEY holds two things. The first 6 characters are
            --          the category (MOB-SM); '-' becomes '_' so it matches
            --          erp_categories.id (MOB_SM).
            REPLACE(LEFT(TRIM(prd_key), 6), '-', '_')            AS cat_id,
            --          The rest (from character 8) is the product code used
            --          in crm_sales (SAM-A55).
            SUBSTRING(TRIM(prd_key), 8, LEN(TRIM(prd_key)))      AS prd_key,
            -- RULE P3: trim the name and replace double spaces with one space
            REPLACE(TRIM(prd_name), '  ', ' ')                   AS prd_name,
            -- RULE P4: brand is written in many cases (samsung, SAMSUNG,
            --          'Samsung '). Write it once in Proper case; short
            --          brands that are acronyms stay in capitals.
            CASE UPPER(TRIM(brand))
                WHEN 'HP'  THEN 'HP'
                WHEN 'LG'  THEN 'LG'
                WHEN 'JBL' THEN 'JBL'
                ELSE UPPER(LEFT(TRIM(brand), 1)) + LOWER(SUBSTRING(TRIM(brand), 2, 50))
            END                                                  AS brand,
            TRY_CAST(TRIM(prd_cost)  AS DECIMAL(12,2))           AS prd_cost,
            TRY_CAST(TRIM(prd_price) AS DECIMAL(12,2))           AS prd_price,
            TRY_CONVERT(DATE, TRIM(start_dt), 23)                AS prd_start_dt,
            -- RULE P5: END_DT cannot be trusted (many end dates are before
            --          their own start date). It is NOT used. A price is valid
            --          until the day before the next START_DT of the same
            --          product -> LEAD() reads the next start date.
            --          The last price of a product gets NULL = current price.
            DATEADD(DAY, -1,
                LEAD(TRY_CONVERT(DATE, TRIM(start_dt), 23)) OVER (
                    PARTITION BY TRIM(prd_key)
                    ORDER BY TRY_CONVERT(DATE, TRIM(start_dt), 23)
                )
            )                                                    AS prd_end_dt
        FROM dedup
        WHERE rn = 1;

        PRINT '>> silver.crm_products   : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        /*---------------------------------------------------------------------
          silver.crm_sales
        ---------------------------------------------------------------------*/
        SET @start = SYSDATETIME();
        TRUNCATE TABLE silver.crm_sales;

        WITH cleaned AS (
            SELECT
                TRIM(order_no)                                   AS order_no,
                -- RULE S1: order_date text YYYYMMDD -> DATE (style 112)
                TRY_CONVERT(DATE, TRIM(order_date), 112)         AS order_date,
                TRIM(delivery_date)                              AS raw_delivery,
                -- RULE S2: channel has 6 labels -> 2 channels
                --          In-Store / Store / STORE / store -> 'Store'
                --          Online / online / Website / Web  -> 'Online'
                CASE
                    WHEN UPPER(TRIM(channel)) IN ('STORE', 'IN-STORE')        THEN 'Store'
                    WHEN UPPER(TRIM(channel)) IN ('ONLINE', 'WEBSITE', 'WEB') THEN 'Online'
                    ELSE 'n/a'
                END                                              AS channel,
                -- RULE S3: store code is written as NV-01, nv-01, NV 01, NV01,
                --          ' NV-01'. Remove spaces and '-', then rebuild as
                --          'NV-' + the 2-digit number. Empty (online) -> NULL.
                CASE
                    WHEN NULLIF(TRIM(store_code), '') IS NULL THEN NULL
                    ELSE 'NV-' + RIGHT(REPLACE(REPLACE(UPPER(TRIM(store_code)), ' ', ''), '-', ''), 2)
                END                                              AS store_code,
                -- RULE S4: empty CST_ID -> NULL (walk-in customer)
                TRY_CAST(NULLIF(TRIM(cst_id), '') AS INT)        AS cst_id,
                -- RULE S5: product code has extra spaces and lower case
                UPPER(TRIM(prd_key))                             AS prd_key,
                TRY_CAST(TRIM(qty) AS INT)                       AS qty,
                TRY_CAST(NULLIF(TRIM(price), '') AS DECIMAL(12,2)) AS raw_price,
                TRY_CAST(NULLIF(TRIM(sales), '') AS DECIMAL(12,2)) AS raw_sales,
                -- RULE S6: payment has 14 labels -> 4 methods
                CASE
                    WHEN UPPER(TRIM(payment)) = 'CASH'                               THEN 'Cash'
                    WHEN UPPER(TRIM(payment)) IN ('CARD', 'CREDIT CARD', 'VISA')     THEN 'Card'
                    WHEN UPPER(TRIM(payment)) IN ('INSTAPAY', 'INSTA PAY')           THEN 'InstaPay'
                    WHEN UPPER(TRIM(payment)) IN ('INSTALLMENTS', 'INSTALLMENT', 'VALU') THEN 'Installments'
                    ELSE 'n/a'
                END                                              AS payment
            FROM bronze.crm_sales
        ),
        dedup AS (
            -- RULE S7: some rows were uploaded twice (same order, same product,
            --          same values). Keep one row per (order_no, prd_key).
            --          The copies are identical, so which one is kept does
            --          not matter -> ORDER BY (SELECT NULL).
            SELECT *,
                   ROW_NUMBER() OVER (
                       PARTITION BY order_no, prd_key
                       ORDER BY (SELECT NULL)
                   ) AS rn
            FROM cleaned
        ),
        priced AS (
            -- RULE S8 (price): if PRICE is missing, zero or negative,
            --          use SALES / QTY.
            SELECT *,
                   CASE
                       WHEN raw_price IS NULL OR raw_price <= 0
                           THEN raw_sales / NULLIF(qty, 0)
                       ELSE raw_price
                   END AS price
            FROM dedup
            WHERE rn = 1
        )
        INSERT INTO silver.crm_sales
            (order_no, order_date, delivery_date, channel, store_code,
             cst_id, prd_key, qty, price, sales, payment)
        SELECT
            order_no,
            order_date,
            -- RULE S9: only online orders are delivered. A delivery date that
            --          is empty, '0', broken (not 8 digits, e.g. 2023030) or
            --          before the order date is unknown -> NULL.
            --          Store orders always get NULL.
            CASE
                WHEN channel = 'Online'
                 AND LEN(raw_delivery) = 8
                 AND TRY_CONVERT(DATE, raw_delivery, 112) >= order_date
                    THEN TRY_CONVERT(DATE, raw_delivery, 112)
                ELSE NULL
            END                                                  AS delivery_date,
            channel,
            store_code,
            cst_id,
            prd_key,
            qty,
            price,
            -- RULE S10 (sales): SALES must equal QTY x PRICE. If SALES is
            --          missing, zero, negative or does not match (some values
            --          have an extra 0, e.g. 16399 -> 163990), use QTY x PRICE.
            CASE
                WHEN raw_sales IS NULL OR raw_sales <= 0 OR raw_sales <> qty * price
                    THEN qty * price
                ELSE raw_sales
            END                                                  AS sales,
            payment
        FROM priced;

        PRINT '>> silver.crm_sales      : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        /*---------------------------------------------------------------------
          silver.erp_cust_demo
        ---------------------------------------------------------------------*/
        SET @start = SYSDATETIME();
        TRUNCATE TABLE silver.erp_cust_demo;

        INSERT INTO silver.erp_cust_demo (cid, bdate, gender, governorate)
        SELECT
            -- RULE E1: the key is written ' NV00010245', 'nv00010245' or
            --          'NV-00010245'. TRIM + UPPER + remove '-' so it is
            --          written exactly like crm_customers.cst_key.
            REPLACE(UPPER(TRIM(cid)), '-', '')                   AS cid,
            -- RULE E2: a birth date in the future or before 1925 is
            --          impossible (e.g. 1900-01-01, 2034-...) -> NULL
            CASE
                WHEN TRY_CONVERT(DATE, TRIM(bdate), 23) > CAST(GETDATE() AS DATE)
                  OR TRY_CONVERT(DATE, TRIM(bdate), 23) < '1925-01-01'
                    THEN NULL
                ELSE TRY_CONVERT(DATE, TRIM(bdate), 23)
            END                                                  AS bdate,
            -- RULE E3: gender in many cases (M, male, MALE, F, female ...)
            --          -> Male / Female, empty -> 'n/a'
            CASE UPPER(TRIM(gender))
                WHEN 'M'      THEN 'Male'
                WHEN 'MALE'   THEN 'Male'
                WHEN 'F'      THEN 'Female'
                WHEN 'FEMALE' THEN 'Female'
                ELSE 'n/a'
            END                                                  AS gender,
            -- RULE E4: governorate spellings -> one standard name
            --          (see silver.fn_clean_governorate)
            silver.fn_clean_governorate(governorate)             AS governorate
        FROM bronze.erp_cust_demo;

        PRINT '>> silver.erp_cust_demo  : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        /*---------------------------------------------------------------------
          silver.erp_stores
        ---------------------------------------------------------------------*/
        SET @start = SYSDATETIME();
        TRUNCATE TABLE silver.erp_stores;

        INSERT INTO silver.erp_stores
            (store_code, store_name, governorate, store_type, open_date, is_active)
        SELECT
            UPPER(TRIM(store_code))                              AS store_code,
            -- RULE T1: trim the name and replace double spaces with one
            REPLACE(TRIM(store_name), '  ', ' ')                 AS store_name,
            -- RULE T2: governorate spellings -> one standard name
            silver.fn_clean_governorate(governorate)             AS governorate,
            -- RULE T3: store type in many cases -> Mall / Street / Megastore
            CASE UPPER(TRIM(store_type))
                WHEN 'MALL'      THEN 'Mall'
                WHEN 'STREET'    THEN 'Street'
                WHEN 'MEGASTORE' THEN 'Megastore'
                ELSE 'n/a'
            END                                                  AS store_type,
            -- RULE T4: open date is written DD/MM/YYYY -> style 103.
            --          (Without the style, 01/03/2018 could be read as 3 Jan.)
            TRY_CONVERT(DATE, TRIM(open_date), 103)              AS open_date,
            -- RULE T5: active flag written as Y / Yes / 1 -> Yes / No
            CASE
                WHEN UPPER(TRIM(is_active)) IN ('Y', 'YES', '1', 'TRUE')  THEN 'Yes'
                WHEN UPPER(TRIM(is_active)) IN ('N', 'NO', '0', 'FALSE') THEN 'No'
                ELSE 'n/a'
            END                                                  AS is_active
        FROM bronze.erp_stores;

        PRINT '>> silver.erp_stores     : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        /*---------------------------------------------------------------------
          silver.erp_categories
        ---------------------------------------------------------------------*/
        SET @start = SYSDATETIME();
        TRUNCATE TABLE silver.erp_categories;

        INSERT INTO silver.erp_categories (id, cat, subcat, warranty_months)
        SELECT
            UPPER(TRIM(c.id))                                    AS id,
            -- RULE K1: category and subcategory have extra spaces
            TRIM(c.cat)                                          AS cat,
            TRIM(c.subcat)                                       AS subcat,
            -- RULE K2: warranty is text: '12', '1 Year', '2 Years',
            --          '24 Months', '6 Months'. Take the number before the
            --          first space; if the text says YEAR multiply by 12.
            --          A number with no unit is already in months.
            CASE
                WHEN w.txt LIKE '%YEAR%' THEN w.num * 12
                ELSE w.num
            END                                                  AS warranty_months
        FROM bronze.erp_categories AS c
        CROSS APPLY (
            SELECT UPPER(TRIM(c.warranty)) AS txt,
                   TRY_CAST(LEFT(TRIM(c.warranty), CHARINDEX(' ', TRIM(c.warranty) + ' ') - 1) AS INT) AS num
        ) AS w;

        PRINT '>> silver.erp_categories : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        PRINT '=================================================';
        PRINT 'Silver layer loaded. Total time: '
              + CAST(DATEDIFF(MILLISECOND, @batch_start, SYSDATETIME()) AS NVARCHAR) + ' ms';
        PRINT '=================================================';
    END TRY
    BEGIN CATCH
        PRINT '=================================================';
        PRINT 'ERROR while loading the Silver layer';
        PRINT 'Message : ' + ERROR_MESSAGE();
        PRINT 'Number  : ' + CAST(ERROR_NUMBER() AS NVARCHAR);
        PRINT 'Line    : ' + CAST(ERROR_LINE() AS NVARCHAR);
        PRINT '=================================================';
    END CATCH
END;
GO
