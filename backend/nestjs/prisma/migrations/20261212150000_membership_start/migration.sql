-- Each customer's individual membership start (their first eligible invoice).
-- PURELY ADDITIVE: one new table and its foreign key; no existing table,
-- column or row changes. Rows are written once and never updated.

-- CreateTable
CREATE TABLE "CustomerMembershipStart" (
    "customerId" UUID NOT NULL,
    "startedAt" TIMESTAMP(3) NOT NULL,
    "eligibleAmountAboveSyp" BIGINT NOT NULL,
    "recordedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "CustomerMembershipStart_pkey" PRIMARY KEY ("customerId")
);

-- AddForeignKey
ALTER TABLE "CustomerMembershipStart" ADD CONSTRAINT "CustomerMembershipStart_customerId_fkey" FOREIGN KEY ("customerId") REFERENCES "CustomerProfile"("userId") ON DELETE CASCADE ON UPDATE CASCADE;
