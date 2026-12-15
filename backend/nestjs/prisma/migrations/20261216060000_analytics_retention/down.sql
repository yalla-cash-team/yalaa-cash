-- Rollback for 20261216060000_analytics_retention. Roll the API back first
-- (the retention job writes to this table). Archived daily totals are lost.
DROP TABLE IF EXISTS "AppEventDailyStat";
DROP INDEX IF EXISTS "AppEvent_occurredAt_idx";
DELETE FROM "_prisma_migrations" WHERE "migration_name" = '20261216060000_analytics_retention';
