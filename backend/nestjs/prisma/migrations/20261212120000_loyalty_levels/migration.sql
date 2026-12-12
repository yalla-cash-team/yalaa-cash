-- Membership levels (Silver / Gold / Platinum / Diamond). PURELY ADDITIVE:
-- new enum types, new tables, their indexes and foreign keys. No existing
-- table, column or row is changed. The only ALTER TABLE statements add
-- foreign keys ON THE NEW TABLES (pointing at CustomerProfile / LoyaltyLevel).
--
-- Levels are computed from "LoyaltyTransaction", which this feature only
-- reads: invoice registration, QR, commission, points, wallet and settlement
-- data are never written. The program row is created switched OFF on first
-- use; nothing is enabled by this migration.

-- CreateEnum
CREATE TYPE "LoyaltyRuleChangeStatus" AS ENUM ('DRAFT', 'SIMULATED', 'ACTIVATED', 'DISCARDED');

-- CreateEnum
CREATE TYPE "LoyaltyFraudFlagStatus" AS ENUM ('OPEN', 'REVIEWED_OK', 'REVIEWED_SUSPICIOUS');

-- CreateTable
CREATE TABLE "LoyaltyProgram" (
    "id" INTEGER NOT NULL DEFAULT 1,
    "isEnabled" BOOLEAN NOT NULL DEFAULT false,
    "windowDays" INTEGER NOT NULL DEFAULT 90,
    "activityBlockDays" INTEGER NOT NULL DEFAULT 7,
    "eligibleAmountAboveSyp" BIGINT NOT NULL DEFAULT 100,
    "referenceValueSyp" BIGINT,
    "simulationValidityHours" INTEGER NOT NULL DEFAULT 24,
    "rulesVersion" INTEGER NOT NULL DEFAULT 0,
    "rulesFingerprint" TEXT,
    "activatedAt" TIMESTAMP(3),
    "updatedByUserId" UUID,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "LoyaltyProgram_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "LoyaltyLevel" (
    "key" TEXT NOT NULL,
    "rank" INTEGER NOT NULL,
    "nameAr" TEXT NOT NULL,
    "minPurchaseCount" INTEGER NOT NULL,
    "minActiveWeeks" INTEGER NOT NULL,
    "valueMultiplier" INTEGER NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "LoyaltyLevel_pkey" PRIMARY KEY ("key")
);

-- CreateTable
CREATE TABLE "LoyaltyBenefit" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "levelKey" TEXT NOT NULL,
    "textAr" TEXT NOT NULL,
    "displayOrder" INTEGER NOT NULL DEFAULT 0,
    "isActive" BOOLEAN NOT NULL DEFAULT true,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "LoyaltyBenefit_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "CustomerLoyaltyStatus" (
    "customerId" UUID NOT NULL,
    "levelKey" TEXT,
    "levelSince" TIMESTAMP(3),
    "rulesVersion" INTEGER NOT NULL,
    "purchaseCount" INTEGER NOT NULL,
    "purchaseValueSyp" BIGINT NOT NULL,
    "activeWeeks" INTEGER NOT NULL,
    "computedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "CustomerLoyaltyStatus_pkey" PRIMARY KEY ("customerId")
);

-- CreateTable
CREATE TABLE "LoyaltyLevelHistory" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "customerId" UUID NOT NULL,
    "fromLevelKey" TEXT,
    "toLevelKey" TEXT,
    "reason" TEXT NOT NULL,
    "rulesVersion" INTEGER NOT NULL,
    "purchaseCount" INTEGER NOT NULL,
    "purchaseValueSyp" BIGINT NOT NULL,
    "activeWeeks" INTEGER NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "LoyaltyLevelHistory_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "LoyaltyAuditLog" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "actorUserId" UUID,
    "action" TEXT NOT NULL,
    "details" JSONB NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "LoyaltyAuditLog_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "LoyaltyFraudFlag" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "ruleKey" TEXT NOT NULL,
    "dedupeKey" TEXT NOT NULL,
    "customerId" UUID,
    "storeId" UUID,
    "merchantAccountId" UUID,
    "details" JSONB NOT NULL,
    "status" "LoyaltyFraudFlagStatus" NOT NULL DEFAULT 'OPEN',
    "reviewNote" TEXT,
    "reviewedByUserId" UUID,
    "reviewedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "LoyaltyFraudFlag_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "LoyaltyRuleChange" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "status" "LoyaltyRuleChangeStatus" NOT NULL DEFAULT 'DRAFT',
    "baseRulesVersion" INTEGER NOT NULL,
    "proposedRules" JSONB NOT NULL,
    "rulesFingerprint" TEXT NOT NULL,
    "simulationId" UUID,
    "simulationResult" JSONB,
    "simulatedAt" TIMESTAMP(3),
    "createdByUserId" UUID NOT NULL,
    "approvedByUserId" UUID,
    "activatedAt" TIMESTAMP(3),
    "discardedAt" TIMESTAMP(3),
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "LoyaltyRuleChange_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "LoyaltyLevel_rank_key" ON "LoyaltyLevel"("rank");

-- CreateIndex
CREATE INDEX "LoyaltyBenefit_levelKey_isActive_displayOrder_idx" ON "LoyaltyBenefit"("levelKey", "isActive", "displayOrder");

-- CreateIndex
CREATE INDEX "CustomerLoyaltyStatus_levelKey_idx" ON "CustomerLoyaltyStatus"("levelKey");

-- CreateIndex
CREATE INDEX "LoyaltyLevelHistory_customerId_createdAt_idx" ON "LoyaltyLevelHistory"("customerId", "createdAt");

-- CreateIndex
CREATE INDEX "LoyaltyAuditLog_createdAt_idx" ON "LoyaltyAuditLog"("createdAt");

-- CreateIndex
CREATE INDEX "LoyaltyAuditLog_action_createdAt_idx" ON "LoyaltyAuditLog"("action", "createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "LoyaltyFraudFlag_dedupeKey_key" ON "LoyaltyFraudFlag"("dedupeKey");

-- CreateIndex
CREATE INDEX "LoyaltyFraudFlag_status_createdAt_idx" ON "LoyaltyFraudFlag"("status", "createdAt");

-- CreateIndex
CREATE INDEX "LoyaltyFraudFlag_customerId_idx" ON "LoyaltyFraudFlag"("customerId");

-- CreateIndex
CREATE INDEX "LoyaltyRuleChange_status_createdAt_idx" ON "LoyaltyRuleChange"("status", "createdAt");

-- AddForeignKey
ALTER TABLE "LoyaltyBenefit" ADD CONSTRAINT "LoyaltyBenefit_levelKey_fkey" FOREIGN KEY ("levelKey") REFERENCES "LoyaltyLevel"("key") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "CustomerLoyaltyStatus" ADD CONSTRAINT "CustomerLoyaltyStatus_customerId_fkey" FOREIGN KEY ("customerId") REFERENCES "CustomerProfile"("userId") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "LoyaltyLevelHistory" ADD CONSTRAINT "LoyaltyLevelHistory_customerId_fkey" FOREIGN KEY ("customerId") REFERENCES "CustomerProfile"("userId") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "LoyaltyFraudFlag" ADD CONSTRAINT "LoyaltyFraudFlag_customerId_fkey" FOREIGN KEY ("customerId") REFERENCES "CustomerProfile"("userId") ON DELETE CASCADE ON UPDATE CASCADE;

