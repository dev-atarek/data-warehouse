/* =============================================================================
   Create the database and the three schemas (Bronze / Silver / Gold)
   WARNING: drops NileVoltDWH if it already exists.
============================================================================= */
USE master;
GO
IF EXISTS (SELECT 1 FROM sys.databases WHERE name = 'NileVoltDWH')
BEGIN
    ALTER DATABASE NileVoltDWH SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE NileVoltDWH;
END;
GO
CREATE DATABASE NileVoltDWH;
GO
USE NileVoltDWH;
GO
CREATE SCHEMA bronze;
GO
CREATE SCHEMA silver;
GO
CREATE SCHEMA gold;
GO
