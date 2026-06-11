/* ============================================================================
   setup_logging.sql

   Creates the observability layer for the ingestion pipeline:
       1. dbo.pipeline_log         - one row per file, per pipeline run
       2. dbo.usp_log_file_result  - the procedure the ADF pipeline calls to
                                     write each of those rows

   Run this once against the target database (sri-sqldb) in SSMS or the Azure
   portal query editor BEFORE running the pipeline. The script is safe to
   re-run; it drops and recreates both objects.
   ============================================================================ */

----------------------------------------------------------------------------
-- 1. The control / log table
--    One row is written for every file the ForEach processes, recording
--    whether the copy succeeded, how many rows landed, and why it failed.
----------------------------------------------------------------------------
IF OBJECT_ID('dbo.pipeline_log', 'U') IS NOT NULL
    DROP TABLE dbo.pipeline_log;
GO

CREATE TABLE dbo.pipeline_log
(
    log_id          INT IDENTITY(1,1) PRIMARY KEY,
    run_id          NVARCHAR(100)  NOT NULL,   -- ADF RunId; groups all files from one run
    file_name       NVARCHAR(400)  NOT NULL,   -- the file the ForEach was processing
    target_table    NVARCHAR(400)  NULL,       -- the table it was written to
    status          NVARCHAR(20)   NOT NULL,   -- 'SUCCESS' or 'FAILED'
    rows_copied     BIGINT         NULL,       -- the column that exposes silent zero-row loads
    error_message   NVARCHAR(MAX)  NULL,       -- populated only on failure
    logged_at_utc   DATETIME2      NOT NULL DEFAULT SYSUTCDATETIME()
);
GO

----------------------------------------------------------------------------
-- 2. The logging procedure
--    Called once per file from inside the ForEach: on the success path with
--    the real row count, and on the failure path with the error message.
----------------------------------------------------------------------------
IF OBJECT_ID('dbo.usp_log_file_result', 'P') IS NOT NULL
    DROP PROCEDURE dbo.usp_log_file_result;
GO

CREATE PROCEDURE dbo.usp_log_file_result
    @run_id        NVARCHAR(100),
    @file_name     NVARCHAR(400),
    @target_table  NVARCHAR(400) = NULL,
    @status        NVARCHAR(20),
    @rows_copied   BIGINT        = NULL,
    @error_message NVARCHAR(MAX) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    INSERT INTO dbo.pipeline_log
        (run_id, file_name, target_table, status, rows_copied, error_message)
    VALUES
        (@run_id, @file_name, @target_table, @status, @rows_copied, @error_message);
END
GO

PRINT 'pipeline_log table and usp_log_file_result procedure created.';
GO