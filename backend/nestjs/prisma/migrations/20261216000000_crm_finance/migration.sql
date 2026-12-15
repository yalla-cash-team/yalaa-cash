-- Platform expansion phases 1-2: customer notes, configurable insight
-- thresholds and financial review alerts.
-- PURELY ADDITIVE: one new enum and three new tables. No existing row or
-- column changes. Rollback: down.sql (drops only what is created here).
-- CreateEnum
CREATE TYPE "FinancialAlertStatus" AS ENUM ('OPEN', 'DISMISSED', 'CONFIRMED');

-- CreateTable
CREATE TABLE "CustomerNote" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "customerId" UUID NOT NULL,
    "authorUserId" UUID,
    "authorName" TEXT NOT NULL,
    "body" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CustomerNote_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "InsightSettings" (
    "id" INTEGER NOT NULL DEFAULT 1,
    "evaluationDays" INTEGER NOT NULL DEFAULT 90,
    "highFrequencyMinPurchases" INTEGER NOT NULL DEFAULT 4,
    "declineMinPreviousPurchases" INTEGER NOT NULL DEFAULT 2,
    "declineDropPercent" INTEGER NOT NULL DEFAULT 50,
    "duplicateWindowMinutes" INTEGER NOT NULL DEFAULT 10,
    "largePurchaseSyp" BIGINT,
    "burstCount" INTEGER NOT NULL DEFAULT 5,
    "burstWindowMinutes" INTEGER NOT NULL DEFAULT 60,
    "conversionWindowDays" INTEGER NOT NULL DEFAULT 7,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "InsightSettings_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "FinancialAlert" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "kind" TEXT NOT NULL,
    "fingerprint" TEXT NOT NULL,
    "severity" TEXT NOT NULL,
    "storeId" UUID,
    "customerId" UUID,
    "transactionIds" TEXT[],
    "details" JSONB NOT NULL,
    "status" "FinancialAlertStatus" NOT NULL DEFAULT 'OPEN',
    "reviewedByUserId" UUID,
    "reviewedAt" TIMESTAMP(3),
    "reviewNote" TEXT,
    "detectedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "FinancialAlert_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE INDEX "CustomerNote_customerId_createdAt_idx" ON "CustomerNote"("customerId", "createdAt");

-- CreateIndex
CREATE UNIQUE INDEX "FinancialAlert_fingerprint_key" ON "FinancialAlert"("fingerprint");

-- CreateIndex
CREATE INDEX "FinancialAlert_status_detectedAt_idx" ON "FinancialAlert"("status", "detectedAt");

-- CreateIndex
CREATE INDEX "FinancialAlert_kind_status_idx" ON "FinancialAlert"("kind", "status");

-- AddForeignKey
ALTER TABLE "CustomerNote" ADD CONSTRAINT "CustomerNote_customerId_fkey" FOREIGN KEY ("customerId") REFERENCES "CustomerProfile"("userId") ON DELETE CASCADE ON UPDATE CASCADE;

