-- Rollback for 20261216030000_campaigns. Roll the API back first.
-- Enum values cannot be dropped in PostgreSQL without recreating the type;
-- they are left in place (unused and harmless). Campaign rows that are
-- still SCHEDULED/SENDING/CANCELLED are marked FAILED so older code reads
-- them as plain, finished broadcasts.
UPDATE "NotificationBroadcast" SET "status" = 'FAILED', "errorMessage" = COALESCE("errorMessage", 'Campaign rolled back before sending.')
  WHERE "status" IN ('SCHEDULED', 'SENDING', 'CANCELLED');
DROP INDEX IF EXISTS "NotificationBroadcast_status_scheduledAt_idx";
ALTER TABLE "NotificationBroadcast"
  DROP COLUMN IF EXISTS "audience",
  DROP COLUMN IF EXISTS "audienceKey",
  DROP COLUMN IF EXISTS "audienceLabel",
  DROP COLUMN IF EXISTS "cancelledAt",
  DROP COLUMN IF EXISTS "cancelledByUserId",
  DROP COLUMN IF EXISTS "scheduledAt",
  DROP COLUMN IF EXISTS "sendStartedAt";
DELETE FROM "_prisma_migrations" WHERE "migration_name" = '20261216030000_campaigns';
