-- Rollback for 20261216020000_admin_staff_audit. Roll the API back first.
-- The audit log is dropped with it: export it beforehand if it must be kept.
DROP TABLE IF EXISTS "AdminAuditLog";
ALTER TABLE "AdminProfile" DROP COLUMN IF EXISTS "staffRole";
ALTER TABLE "AdminProfile" DROP COLUMN IF EXISTS "extraPermissions";
DROP TYPE IF EXISTS "AdminStaffRole";
DELETE FROM "_prisma_migrations" WHERE "migration_name" = '20261216020000_admin_staff_audit';
