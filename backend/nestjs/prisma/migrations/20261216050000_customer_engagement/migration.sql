-- Phase 6: feature flags, minimal app usage events, verified-purchase store
-- ratings and offer audiences. Purely additive; every flag starts OFF, so
-- published apps and the API behave exactly as before.
-- AlterTable
ALTER TABLE "StoreOffer" ADD COLUMN     "audienceSegments" TEXT[] DEFAULT ARRAY[]::TEXT[];

-- CreateTable
CREATE TABLE "FeatureFlag" (
    "key" TEXT NOT NULL,
    "enabled" BOOLEAN NOT NULL DEFAULT false,
    "updatedByUserId" UUID,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "FeatureFlag_pkey" PRIMARY KEY ("key")
);

-- CreateTable
CREATE TABLE "AppEvent" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "userId" UUID,
    "sessionId" TEXT NOT NULL,
    "name" TEXT NOT NULL,
    "screen" TEXT,
    "storeId" UUID,
    "offerId" UUID,
    "broadcastId" UUID,
    "appVersion" TEXT,
    "platform" TEXT,
    "dedupKey" TEXT NOT NULL,
    "occurredAt" TIMESTAMP(3) NOT NULL,
    "receivedAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT "AppEvent_pkey" PRIMARY KEY ("id")
);

-- CreateTable
CREATE TABLE "StoreRating" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "storeId" UUID NOT NULL,
    "customerId" UUID NOT NULL,
    "rating" INTEGER NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "StoreRating_pkey" PRIMARY KEY ("id")
);

-- CreateIndex
CREATE UNIQUE INDEX "AppEvent_dedupKey_key" ON "AppEvent"("dedupKey");

-- CreateIndex
CREATE INDEX "AppEvent_name_occurredAt_idx" ON "AppEvent"("name", "occurredAt");

-- CreateIndex
CREATE INDEX "AppEvent_userId_occurredAt_idx" ON "AppEvent"("userId", "occurredAt");

-- CreateIndex
CREATE INDEX "AppEvent_broadcastId_idx" ON "AppEvent"("broadcastId");

-- CreateIndex
CREATE INDEX "StoreRating_storeId_idx" ON "StoreRating"("storeId");

-- CreateIndex
CREATE UNIQUE INDEX "StoreRating_storeId_customerId_key" ON "StoreRating"("storeId", "customerId");

-- AddForeignKey
ALTER TABLE "AppEvent" ADD CONSTRAINT "AppEvent_userId_fkey" FOREIGN KEY ("userId") REFERENCES "User"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "StoreRating" ADD CONSTRAINT "StoreRating_storeId_fkey" FOREIGN KEY ("storeId") REFERENCES "Store"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "StoreRating" ADD CONSTRAINT "StoreRating_customerId_fkey" FOREIGN KEY ("customerId") REFERENCES "CustomerProfile"("userId") ON DELETE CASCADE ON UPDATE CASCADE;


-- Ratings are whole stars from 1 to 5.
ALTER TABLE "StoreRating" ADD CONSTRAINT "StoreRating_rating_range_check" CHECK ("rating" BETWEEN 1 AND 5);
