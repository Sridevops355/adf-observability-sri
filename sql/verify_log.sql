/* ============================================================================
   verify_log.sql

   Read the log back after a pipeline run to see what actually happened,
   rather than trusting the single green/red status on the run itself.

   In the reference run this returns 6 SUCCESS + 2 FAILED, with the pipeline
   still reporting "Succeeded" - which is exactly the gap these queries close.
   ============================================================================ */

----------------------------------------------------------------------------
-- A) The full picture: every file, its outcome, and its row count.
--    This is the result worth screenshotting.
----------------------------------------------------------------------------
SELECT  file_name,
        status,
        rows_copied,
        target_table,
        LEFT(error_message, 120) AS error_snippet,
        logged_at_utc
FROM    dbo.pipeline_log
ORDER BY logged_at_utc;

----------------------------------------------------------------------------
-- B) The one-line summary: how many files passed, how many failed, and how
--    many rows landed in total.
----------------------------------------------------------------------------
SELECT  status,
        COUNT(*)         AS files,
        SUM(rows_copied) AS total_rows_copied
FROM    dbo.pipeline_log
GROUP BY status;

----------------------------------------------------------------------------
-- C) The silent-failure detector: files that were NOT marked failed but
--    still loaded zero rows. These are the dangerous ones - a "success"
--    that delivered no data. None expected in the reference run, but this
--    is the check that catches the failure that doesn't look like one.
----------------------------------------------------------------------------
SELECT  file_name,
        status,
        rows_copied,
        'Marked SUCCESS but loaded 0 rows - investigate' AS flag
FROM    dbo.pipeline_log
WHERE   status = 'SUCCESS'
  AND   (rows_copied = 0 OR rows_copied IS NULL);

----------------------------------------------------------------------------
-- D) The failures only, with the full error message for each.
----------------------------------------------------------------------------
SELECT  file_name,
        error_message,
        logged_at_utc
FROM    dbo.pipeline_log
WHERE   status = 'FAILED'
ORDER BY logged_at_utc;