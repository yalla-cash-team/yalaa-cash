-- Rollback for 20261216010000_inbox_expiry (run only after rolling the API
-- back to a version that does not read the column).
ALTER TABLE "CustomerNotification" DROP COLUMN IF EXISTS "expiresAt";
DELETE FROM "_prisma_migrations" WHERE "migration_name" = '20261216010000_inbox_expiry';
