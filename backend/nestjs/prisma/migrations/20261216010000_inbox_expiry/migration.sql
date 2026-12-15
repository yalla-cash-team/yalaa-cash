-- Notification inbox expiry. Purely additive: one nullable column, no
-- backfill and no change to any existing row. Existing rows keep NULL and
-- the API treats them as broadcasts that expire 24 hours after createdAt.
ALTER TABLE "CustomerNotification" ADD COLUMN "expiresAt" TIMESTAMP(3);
