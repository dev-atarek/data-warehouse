/*
===============================================================================
 proc_load_bronze.sql  -  Stored procedure bronze.load_bronze
===============================================================================
 Purpose:
   Loads the 6 CSV files into the Bronze tables.
   Load type: FULL LOAD -> TRUNCATE the table, then BULK INSERT the whole file.
   Prints the load time of every table and of the whole batch.
   Any error is caught by TRY...CATCH and printed.

 Parameter:
   @base_path  Folder that contains source_crm\ and source_erp\.
               It must end with a backslash.

 IMPORTANT (SQL Server Express):
   BULK INSERT is executed by the SQL Server service, not by SSMS. The service
   must be able to read the folder. A folder such as C:\NileVolt\ works;
   Desktop, Downloads or OneDrive folders often fail with "Access is denied".

 About the files:
   - Comma separated, first row = header  -> FIRSTROW = 2
   - Lines end with CR+LF (Windows). In BULK INSERT, ROWTERMINATOR = '\n'
     means CR+LF, so no stray CR character ends up in the last column.

 Usage:
   EXEC bronze.load_bronze;                                 -- default path
   EXEC bronze.load_bronze @base_path = N'D:\data\NileVolt\';
===============================================================================
*/

USE NileVoltDWH;
GO

CREATE OR ALTER PROCEDURE bronze.load_bronze
    @base_path NVARCHAR(400) = N'C:\NileVolt\datasets\'
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @batch_start DATETIME2 = SYSDATETIME(),
            @start       DATETIME2,
            @sql         NVARCHAR(MAX),
            -- the same options for every file
            @options     NVARCHAR(400) = N' WITH (FIRSTROW = 2, FIELDTERMINATOR = '','', '
                                       + N'ROWTERMINATOR = ''\n'', CODEPAGE = ''65001'', TABLOCK);';

    BEGIN TRY
        PRINT '=================================================';
        PRINT 'Loading Bronze layer';
        PRINT '=================================================';

        -----------------------------------------------------------------------
        PRINT '--- CRM tables ---';
        -----------------------------------------------------------------------
        -- BULK INSERT does not accept a variable as the file name, so the
        -- statement is built as text (dynamic SQL) and run with sp_executesql.

        SET @start = SYSDATETIME();
        TRUNCATE TABLE bronze.crm_customers;
        SET @sql = N'BULK INSERT bronze.crm_customers FROM '''
                 + @base_path + N'source_crm\crm_customers.csv''' + @options;
        EXEC sp_executesql @sql;
        PRINT '>> bronze.crm_customers  : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        SET @start = SYSDATETIME();
        TRUNCATE TABLE bronze.crm_products;
        SET @sql = N'BULK INSERT bronze.crm_products FROM '''
                 + @base_path + N'source_crm\crm_products.csv''' + @options;
        EXEC sp_executesql @sql;
        PRINT '>> bronze.crm_products   : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        SET @start = SYSDATETIME();
        TRUNCATE TABLE bronze.crm_sales;
        SET @sql = N'BULK INSERT bronze.crm_sales FROM '''
                 + @base_path + N'source_crm\crm_sales.csv''' + @options;
        EXEC sp_executesql @sql;
        PRINT '>> bronze.crm_sales      : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        -----------------------------------------------------------------------
        PRINT '--- ERP tables ---';
        -----------------------------------------------------------------------
        SET @start = SYSDATETIME();
        TRUNCATE TABLE bronze.erp_cust_demo;
        SET @sql = N'BULK INSERT bronze.erp_cust_demo FROM '''
                 + @base_path + N'source_erp\erp_cust_demo.csv''' + @options;
        EXEC sp_executesql @sql;
        PRINT '>> bronze.erp_cust_demo  : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        SET @start = SYSDATETIME();
        TRUNCATE TABLE bronze.erp_stores;
        SET @sql = N'BULK INSERT bronze.erp_stores FROM '''
                 + @base_path + N'source_erp\erp_stores.csv''' + @options;
        EXEC sp_executesql @sql;
        PRINT '>> bronze.erp_stores     : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        SET @start = SYSDATETIME();
        TRUNCATE TABLE bronze.erp_categories;
        SET @sql = N'BULK INSERT bronze.erp_categories FROM '''
                 + @base_path + N'source_erp\erp_categories.csv''' + @options;
        EXEC sp_executesql @sql;
        PRINT '>> bronze.erp_categories : '
              + CAST(DATEDIFF(MILLISECOND, @start, SYSDATETIME()) AS NVARCHAR) + ' ms';

        PRINT '=================================================';
        PRINT 'Bronze layer loaded. Total time: '
              + CAST(DATEDIFF(MILLISECOND, @batch_start, SYSDATETIME()) AS NVARCHAR) + ' ms';
        PRINT '=================================================';
    END TRY
    BEGIN CATCH
        PRINT '=================================================';
        PRINT 'ERROR while loading the Bronze layer';
        PRINT 'Message : ' + ERROR_MESSAGE();
        PRINT 'Number  : ' + CAST(ERROR_NUMBER() AS NVARCHAR);
        PRINT 'Line    : ' + CAST(ERROR_LINE() AS NVARCHAR);
        PRINT '=================================================';
    END CATCH
END;
GO
