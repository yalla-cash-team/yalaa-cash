-- In-app help assistant ("مساعد يلا كاش").
-- Purely additive: creates new tables, one enum and indexes only. No existing
-- table is altered, dropped or written. NOT applied anywhere yet: apply only
-- to a verified database after explicit approval.

-- CreateEnum
CREATE TYPE "AssistantIntentStatus" AS ENUM ('DRAFT', 'APPROVED', 'ARCHIVED');

-- CreateTable
CREATE TABLE "AssistantIntent" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "key" TEXT NOT NULL,
    "category" TEXT NOT NULL,
    "titleAr" TEXT NOT NULL,
    "answerAr" TEXT NOT NULL,
    "resolver" TEXT,
    "keywords" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "followUpKeys" TEXT[] DEFAULT ARRAY[]::TEXT[],
    "status" "AssistantIntentStatus" NOT NULL DEFAULT 'DRAFT',
    "displayOrder" INTEGER NOT NULL DEFAULT 0,
    "approvedByUserId" UUID,
    "approvedAt" TIMESTAMP(3),
    "updatedByUserId" UUID,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "AssistantIntent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "AssistantPhrase" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "intentId" UUID NOT NULL,
    "textAr" TEXT NOT NULL,
    "normalized" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AssistantPhrase_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "AssistantSynonym" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "term" TEXT NOT NULL,
    "canonical" TEXT NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AssistantSynonym_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "AssistantQueryLog" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "customerId" UUID NOT NULL,
    "maskedText" TEXT NOT NULL,
    "outcome" TEXT NOT NULL,
    "intentKey" TEXT,
    "confidence" DOUBLE PRECISION NOT NULL,
    "helpful" BOOLEAN,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AssistantQueryLog_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "AssistantIntent_key_key" ON "AssistantIntent"("key");

-- CreateIndex
CREATE INDEX "AssistantIntent_status_category_displayOrder_idx" ON "AssistantIntent"("status", "category", "displayOrder");

-- CreateIndex
CREATE INDEX "AssistantPhrase_intentId_idx" ON "AssistantPhrase"("intentId");

-- CreateIndex
CREATE UNIQUE INDEX "AssistantSynonym_term_key" ON "AssistantSynonym"("term");

-- CreateIndex
CREATE INDEX "AssistantQueryLog_createdAt_idx" ON "AssistantQueryLog"("createdAt");

-- CreateIndex
CREATE INDEX "AssistantQueryLog_customerId_createdAt_idx" ON "AssistantQueryLog"("customerId", "createdAt");

-- CreateIndex
CREATE INDEX "AssistantQueryLog_outcome_createdAt_idx" ON "AssistantQueryLog"("outcome", "createdAt");

-- AddForeignKey
ALTER TABLE "AssistantPhrase" ADD CONSTRAINT "AssistantPhrase_intentId_fkey" FOREIGN KEY ("intentId") REFERENCES "AssistantIntent"("id") ON DELETE CASCADE ON UPDATE CASCADE;

