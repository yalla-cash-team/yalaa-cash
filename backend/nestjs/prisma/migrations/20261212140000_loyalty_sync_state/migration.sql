-- Progress marker for the background membership-level synchronization.
-- PURELY ADDITIVE: one new table; no existing table, column or row changes.

-- CreateTable
CREATE TABLE "LoyaltySyncState" (
    "id" INTEGER NOT NULL DEFAULT 1,
    "purchaseCursorAt" TIMESTAMP(3),
    "sweepDate" TEXT,
    "sweepRulesVersion" INTEGER,
    "sweepAfterCustomerId" UUID,
    "sweepFailures" INTEGER NOT NULL DEFAULT 0,
    "sweepCompletedAt" TIMESTAMP(3),
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "LoyaltySyncState_pkey" PRIMARY KEY ("id")
);
