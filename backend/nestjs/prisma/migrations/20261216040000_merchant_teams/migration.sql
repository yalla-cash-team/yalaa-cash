-- Phase 5: merchant team roles, settlement requests and the merchant inbox.
-- Purely additive: every existing MerchantAccount becomes OWNER (the
-- store-wide view it already has); no transaction, settlement or store row
-- is changed.
-- CreateEnum
CREATE TYPE "MerchantRole" AS ENUM ('OWNER', 'CASHIER', 'EMPLOYEE');

-- CreateEnum
CREATE TYPE "MerchantSettlementRequestStatus" AS ENUM ('PENDING', 'RESOLVED', 'DECLINED');

-- AlterTable
ALTER TABLE "MerchantAccount" ADD COLUMN     "createdByUserId" UUID,
ADD COLUMN     "role" "MerchantRole" NOT NULL DEFAULT 'OWNER';

-- CreateTable
CREATE TABLE "MerchantSettlementRequest" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "storeId" UUID NOT NULL,
    "requestedByAccountId" UUID,
    "note" TEXT,
    "status" "MerchantSettlementRequestStatus" NOT NULL DEFAULT 'PENDING',
    "outstandingCountAtRequest" INTEGER NOT NULL DEFAULT 0,
    "outstandingSalesSypAtRequest" BIGINT NOT NULL DEFAULT 0,
    "outstandingCommissionSypAtRequest" BIGINT NOT NULL DEFAULT 0,
    "adminNote" TEXT,
    "handledByUserId" UUID,
    "handledAt" TIMESTAMP(3),
    "settlementId" UUID,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "MerchantSettlementRequest_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "MerchantNotification" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "merchantAccountId" UUID NOT NULL,
    "kind" TEXT NOT NULL,
    "title" TEXT NOT NULL,
    "body" TEXT NOT NULL,
    "data" JSONB,
    "readAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "MerchantNotification_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "MerchantSettlementRequest_storeId_createdAt_idx" ON "MerchantSettlementRequest"("storeId", "createdAt");

-- CreateIndex
CREATE INDEX "MerchantSettlementRequest_status_createdAt_idx" ON "MerchantSettlementRequest"("status", "createdAt");

-- CreateIndex
CREATE INDEX "MerchantNotification_merchantAccountId_readAt_createdAt_idx" ON "MerchantNotification"("merchantAccountId", "readAt", "createdAt");

-- AddForeignKey
ALTER TABLE "MerchantSettlementRequest" ADD CONSTRAINT "MerchantSettlementRequest_storeId_fkey" FOREIGN KEY ("storeId") REFERENCES "Store"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "MerchantSettlementRequest" ADD CONSTRAINT "MerchantSettlementRequest_requestedByAccountId_fkey" FOREIGN KEY ("requestedByAccountId") REFERENCES "MerchantAccount"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "MerchantNotification" ADD CONSTRAINT "MerchantNotification_merchantAccountId_fkey" FOREIGN KEY ("merchantAccountId") REFERENCES "MerchantAccount"("id") ON DELETE CASCADE ON UPDATE CASCADE;

