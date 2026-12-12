-- Nearby stores map and the secondary Home carousel.
-- PURELY ADDITIVE: two nullable columns on "Store" (existing stores keep NULL,
-- no coordinates are invented), one new type and three new tables. No existing
-- column, row, index or constraint changes. Banner (the main carousel) is not
-- touched.

-- CreateEnum
CREATE TYPE "HomeAdDestination" AS ENUM ('NONE', 'STORES_MAP', 'STORE', 'OFFER');

-- AlterTable
ALTER TABLE "Store" ADD COLUMN "latitude" DOUBLE PRECISION,
ADD COLUMN "longitude" DOUBLE PRECISION;

-- Both coordinates or neither, and only real WGS84 values.
ALTER TABLE "Store" ADD CONSTRAINT "Store_coordinates_check" CHECK (
    ("latitude" IS NULL AND "longitude" IS NULL)
    OR (
        "latitude" IS NOT NULL AND "longitude" IS NOT NULL
        AND "latitude" BETWEEN -90 AND 90
        AND "longitude" BETWEEN -180 AND 180
    )
);

-- CreateTable
CREATE TABLE "HomeAd" (
    "id" UUID NOT NULL DEFAULT gen_random_uuid(),
    "title" TEXT NOT NULL,
    "destination" "HomeAdDestination" NOT NULL DEFAULT 'NONE',
    "storeId" UUID,
    "offerId" UUID,
    "governorateId" UUID,
    "imageVersion" INTEGER NOT NULL DEFAULT 0,
    "isActive" BOOLEAN NOT NULL DEFAULT false,
    "displayOrder" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "HomeAd_pkey" PRIMARY KEY ("id"),
    -- A reference may only exist for its own destination. It may be missing
    -- (the offer was deleted): such an ad is hidden, never shown broken.
    CONSTRAINT "HomeAd_destination_check" CHECK (
        ("storeId" IS NULL OR "destination" = 'STORE')
        AND ("offerId" IS NULL OR "destination" = 'OFFER')
    )
);

-- CreateTable
CREATE TABLE "HomeAdImage" (
    "homeAdId" UUID NOT NULL,
    "contentType" TEXT NOT NULL,
    "data" BYTEA NOT NULL,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "HomeAdImage_pkey" PRIMARY KEY ("homeAdId")
);

-- CreateTable
CREATE TABLE "DiscoverySettings" (
    "id" INTEGER NOT NULL DEFAULT 1,
    "homeAdsEnabled" BOOLEAN NOT NULL DEFAULT true,
    "mapEnabled" BOOLEAN NOT NULL DEFAULT false,
    "tilesEnabled" BOOLEAN NOT NULL DEFAULT false,
    "tileUrlTemplate" TEXT,
    "tileAttribution" TEXT,
    "tileAttributionUrl" TEXT,
    "tileMaxZoom" INTEGER NOT NULL DEFAULT 18,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "DiscoverySettings_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "DiscoverySettings_single_row" CHECK ("id" = 1)
);

-- CreateIndex
CREATE INDEX "HomeAd_isActive_displayOrder_idx" ON "HomeAd"("isActive", "displayOrder");

-- AddForeignKey
ALTER TABLE "HomeAd" ADD CONSTRAINT "HomeAd_storeId_fkey" FOREIGN KEY ("storeId") REFERENCES "Store"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HomeAd" ADD CONSTRAINT "HomeAd_offerId_fkey" FOREIGN KEY ("offerId") REFERENCES "StoreOffer"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HomeAd" ADD CONSTRAINT "HomeAd_governorateId_fkey" FOREIGN KEY ("governorateId") REFERENCES "Governorate"("id") ON DELETE SET NULL ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "HomeAdImage" ADD CONSTRAINT "HomeAdImage_homeAdId_fkey" FOREIGN KEY ("homeAdId") REFERENCES "HomeAd"("id") ON DELETE CASCADE ON UPDATE CASCADE;
