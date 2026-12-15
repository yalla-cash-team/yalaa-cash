-- Rollback for 20261216050000_customer_engagement. Roll the API back first.
-- Usage events and ratings are dropped with their tables.
DROP TABLE IF EXISTS "StoreRating";
DROP TABLE IF EXISTS "AppEvent";
DROP TABLE IF EXISTS "FeatureFlag";
ALTER TABLE "StoreOffer" DROP COLUMN IF EXISTS "audienceSegments";
DELETE FROM "_prisma_migrations" WHERE "migration_name" = '20261216050000_customer_engagement';
