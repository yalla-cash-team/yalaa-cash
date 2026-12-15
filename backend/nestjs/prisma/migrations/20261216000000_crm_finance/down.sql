-- Rollback of 20261216000000_crm_finance (run manually, only if needed).
-- Drops only the objects that migration created; no existing data is touched.
DROP TABLE IF EXISTS "FinancialAlert";
DROP TABLE IF EXISTS "InsightSettings";
DROP TABLE IF EXISTS "CustomerNote";
DROP TYPE IF EXISTS "FinancialAlertStatus";
DELETE FROM "_prisma_migrations" WHERE "migration_name" = '20261216000000_crm_finance';
