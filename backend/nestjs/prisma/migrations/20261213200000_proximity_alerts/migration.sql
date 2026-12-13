-- Nearby-store notifications, controlled by administrators.
-- PURELY ADDITIVE: three new tables. No existing table, column, row, index or
-- constraint changes. Everything starts switched off: without rows no banner
-- is shown and no store has a notification.

-- CreateTable
CREATE TABLE "ProximityBanner" (
    "id" INTEGER NOT NULL DEFAULT 1,
    "isActive" BOOLEAN NOT NULL DEFAULT false,
    "title" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "buttonLabel" TEXT NOT NULL,
    "imageVersion" INTEGER NOT NULL DEFAULT 0,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "ProximityBanner_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "ProximityBanner_single_row" CHECK ("id" = 1)
);

-- CreateTable
CREATE TABLE "ProximityBannerImage" (
    "bannerId" INTEGER NOT NULL DEFAULT 1,
    "contentType" TEXT NOT NULL,
    "data" BYTEA NOT NULL,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "ProximityBannerImage_pkey" PRIMARY KEY ("bannerId")
);

-- CreateTable
CREATE TABLE "StoreProximityAlert" (
    "storeId" UUID NOT NULL,
    "isEnabled" BOOLEAN NOT NULL DEFAULT false,
    "title" TEXT NOT NULL,
    "body" TEXT NOT NULL,
    "usesOffer" BOOLEAN NOT NULL DEFAULT false,
    "offerId" UUID,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "StoreProximityAlert_pkey" PRIMARY KEY ("storeId"),
    -- An offer may only be linked to a text that is about an offer. The link
    -- may be missing (the offer was deleted): the alert is then paused.
    CONSTRAINT "StoreProximityAlert_offer_check" CHECK ("offerId" IS NULL OR "usesOffer")
);

-- AddForeignKey
ALTER TABLE "ProximityBannerImage" ADD CONSTRAINT "ProximityBannerImage_bannerId_fkey" FOREIGN KEY ("bannerId") REFERENCES "ProximityBanner"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "StoreProximityAlert" ADD CONSTRAINT "StoreProximityAlert_storeId_fkey" FOREIGN KEY ("storeId") REFERENCES "Store"("id") ON DELETE CASCADE ON UPDATE CASCADE;

-- AddForeignKey
ALTER TABLE "StoreProximityAlert" ADD CONSTRAINT "StoreProximityAlert_offerId_fkey" FOREIGN KEY ("offerId") REFERENCES "StoreOffer"("id") ON DELETE SET NULL ON UPDATE CASCADE;
