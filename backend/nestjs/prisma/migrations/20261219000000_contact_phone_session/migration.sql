-- Customer WhatsApp contact number (unverified, optional for existing rows) and
-- the rotation link of refresh tokens. Purely additive: two nullable columns,
-- no backfill, no index and no change to any existing row.
ALTER TABLE "CustomerProfile" ADD COLUMN "contactPhone" TEXT;
ALTER TABLE "RefreshToken" ADD COLUMN "replacedById" UUID;
