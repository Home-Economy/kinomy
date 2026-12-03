-- 0008 Schedule the job runner with pg_cron.
-- pg_cron lives in one database (cron.database_name). Elsewhere (e.g. the test
-- database) this is a no-op, and tests call internal.run_jobs() directly.
DO $$
BEGIN
  IF current_setting('cron.database_name', true) = current_database() THEN
    CREATE EXTENSION IF NOT EXISTS pg_cron;
    PERFORM cron.schedule('kinomy-jobs', '*/15 * * * *', 'SELECT internal.run_jobs()');
  END IF;
END $$;
