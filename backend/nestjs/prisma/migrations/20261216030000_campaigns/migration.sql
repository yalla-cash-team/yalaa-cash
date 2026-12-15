-- Phase 3: notification campaigns. Purely additive: three new enum values
-- and nullable columns on NotificationBroadcast; existing broadcasts keep
-- their rows and meaning (audience NULL = all active customers).
-- AlterEnum
-- This migration adds more than one value to an enum.
-- With PostgreSQL versions 11 and earlier, this is not possible
-- in a single migration. This can be worked around by creating
-- multiple migrations, each migration adding only one value to
-- the enum.


ALTER TYPE "BroadcastStatus" ADD VALUE IF NOT EXISTS 'SCHEDULED';
ALTER TYPE "BroadcastStatus" ADD VALUE IF NOT EXISTS 'SENDING';
ALTER TYPE "BroadcastStatus" ADD VALUE IF NOT EXISTS 'CANCELLED';

-- AlterTable
ALTER TABLE "NotificationBroadcast" ADD COLUMN     "audience" JSONB,
ADD COLUMN     "audienceKey" TEXT,
ADD COLUMN     "audienceLabel" TEXT,
ADD COLUMN     "cancelledAt" TIMESTAMP(3),
ADD COLUMN     "cancelledByUserId" UUID,
ADD COLUMN     "scheduledAt" TIMESTAMP(3),
ADD COLUMN     "sendStartedAt" TIMESTAMP(3);

-- CreateIndex
CREATE INDEX "NotificationBroadcast_status_scheduledAt_idx" ON "NotificationBroadcast"("status", "scheduledAt");

