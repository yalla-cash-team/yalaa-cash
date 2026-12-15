-- Phase 6 follow-up: detailed usage events are kept 90 days, then rolled
-- into anonymous daily totals (no customer id, session or device data) and
-- deleted. Additive only: no existing table or row is changed.

-- CreateTable
CREATE TABLE "AppEventDailyStat" (
    "day" DATE NOT NULL,
    "name" TEXT NOT NULL,
    "dimension" TEXT NOT NULL DEFAULT '',
    "ref" TEXT NOT NULL DEFAULT '',
    "events" INTEGER NOT NULL,
    "customers" INTEGER NOT NULL,

    CONSTRAINT "AppEventDailyStat_pkey" PRIMARY KEY ("day","name","dimension","ref")
);

-- CreateIndex
CREATE INDEX "AppEvent_occurredAt_idx" ON "AppEvent"("occurredAt");
