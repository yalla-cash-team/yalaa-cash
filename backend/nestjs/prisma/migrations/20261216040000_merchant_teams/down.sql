-- Rollback for 20261216040000_merchant_teams. Roll the API back first.
-- Cashier/employee accounts created afterwards remain as plain merchant
-- accounts (older code shows them the store-wide view); deactivate them
-- before rolling back if that is not wanted.
DROP TABLE IF EXISTS "MerchantNotification";
DROP TABLE IF EXISTS "MerchantSettlementRequest";
ALTER TABLE "MerchantAccount" DROP COLUMN IF EXISTS "role";
ALTER TABLE "MerchantAccount" DROP COLUMN IF EXISTS "createdByUserId";
DROP TYPE IF EXISTS "MerchantSettlementRequestStatus";
DROP TYPE IF EXISTS "MerchantRole";
DELETE FROM "_prisma_migrations" WHERE "migration_name" = '20261216040000_merchant_teams';
