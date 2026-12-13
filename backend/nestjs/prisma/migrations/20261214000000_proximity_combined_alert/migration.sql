-- The administrator's text for a nearby-store notification naming several
-- stores. PURELY ADDITIVE: one new table, nothing existing changes. Without a
-- row the built-in default text is used.

-- CreateTable
CREATE TABLE "ProximityCombinedAlert" (
    "id" INTEGER NOT NULL DEFAULT 1,
    "title" TEXT NOT NULL,
    "body" TEXT NOT NULL,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "ProximityCombinedAlert_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "ProximityCombinedAlert_single_row" CHECK ("id" = 1)
);
