-- Synthetic data for the platform-expansion migration rehearsal.
-- Written against the PRODUCTION schema (the first 26 migrations, up to
-- 20261215000000_account_deletion). Never run against a real database.
BEGIN;

INSERT INTO "PlatformSettings" (id, "pointValueSyp", "minCashWithdrawalSyp", "shareRewardPoints", "updatedAt")
VALUES (1, 3.5000, 50000, 25, now());

INSERT INTO "Governorate" (id, "nameAr", "isActive", "updatedAt")
SELECT gen_random_uuid(), 'محافظة ' || g, true, now() FROM generate_series(1, 3) g;

-- 12 stores, commission 3%–7.95% (two decimals).
-- Stores exist before their first invoice (created 200 days ago). Rates
-- have two decimals (3.00, 3.45, 3.90, ...) so exact half-up rounding of the
-- commission is exercised (e.g. 3,000 x 4.35% = 130.5 -> 131).
INSERT INTO "Store" (id, name, category, city, "commissionRate", "governorateId", "createdAt", "updatedAt")
SELECT gen_random_uuid(), 'متجر ' || s, 'فئة ' || s, 'مدينة', 3 + (s % 12) * 0.45,
       (SELECT id FROM "Governorate" ORDER BY "nameAr" LIMIT 1 OFFSET (s % 3)), now() - interval '200 days', now()
FROM generate_series(1, 12) s;

-- One merchant owner per store, one admin.
INSERT INTO "User" (id, role, email, "updatedAt")
SELECT gen_random_uuid(), 'MERCHANT', 'merchant' || row_number() OVER () || '@rehearsal.local', now()
FROM "Store";
INSERT INTO "MerchantAccount" (id, "userId", "storeId", "updatedAt")
SELECT gen_random_uuid(), u.id, s.id, now()
FROM (SELECT id, row_number() OVER (ORDER BY email) n FROM "User" WHERE role = 'MERCHANT') u
JOIN (SELECT id, row_number() OVER (ORDER BY name) n FROM "Store") s USING (n);
INSERT INTO "User" (id, role, email, "updatedAt") VALUES (gen_random_uuid(), 'ADMIN', 'admin@rehearsal.local', now());
INSERT INTO "AdminProfile" ("userId", "displayName", "updatedAt")
SELECT id, 'Owner', now() FROM "User" WHERE role = 'ADMIN';

-- 400 customers.
INSERT INTO "User" (id, role, phone, "authMethod", "createdAt", "updatedAt")
SELECT gen_random_uuid(), 'CUSTOMER', '+9639' || lpad(c::text, 8, '0'), 'PHONE',
       now() - (c || ' hours')::interval, now()
FROM generate_series(1, 400) c;
INSERT INTO "CustomerProfile" ("userId", name, governorate, "governorateId", "updatedAt")
SELECT u.id, 'عميل ' || u.phone, 'محافظة 1', (SELECT id FROM "Governorate" ORDER BY "nameAr" LIMIT 1), now()
FROM "User" u WHERE u.role = 'CUSTOMER';

-- 6,000 invoices whose stored values follow LoyaltyCalculator exactly:
-- commission = round(amount * rate / 100); customer share = round(commission / 2);
-- platform = commission - share; points = floor(share / point value).
WITH c AS (SELECT "userId" id, row_number() OVER (ORDER BY "userId") n FROM "CustomerProfile"),
     m AS (SELECT a.id, a."storeId", s."commissionRate", row_number() OVER (ORDER BY a.id) n
           FROM "MerchantAccount" a JOIN "Store" s ON s.id = a."storeId"),
     t AS (SELECT i, 20000 + (i * 7919) % 480000 AS amount FROM generate_series(1, 6000) i)
INSERT INTO "LoyaltyTransaction" (id, "storeId", "customerId", "merchantAccountId", "amountSyp",
  "commissionRateSnapshot", "commissionAmountSyp", "platformRevenueSyp", "customerShareSyp",
  "pointValueSypSnapshot", "customerPointsEarned", "idempotencyKey", "createdAt")
SELECT gen_random_uuid(), m."storeId", c.id, m.id, t.amount, m."commissionRate",
       x.commission, x.commission - x.share, x.share, 3.5000, floor(x.share / 3.5),
       gen_random_uuid(),
       now() - ((t.i % 120) || ' days')::interval - ((t.i % 24) || ' hours')::interval
FROM t JOIN c ON c.n = 1 + (t.i % 400) JOIN m ON m.n = 1 + (t.i % 12)
CROSS JOIN LATERAL (SELECT round(t.amount * m."commissionRate" / 100) AS commission) k
CROSS JOIN LATERAL (SELECT k.commission, round(k.commission / 2.0) AS share) x;

-- Ledger: one earn entry per invoice; balances follow the ledger.
INSERT INTO "PointsLedgerEntry" (id, "customerId", "entryType", "pointsDelta", "balanceAfter", "transactionId", "createdAt")
SELECT gen_random_uuid(), t."customerId", 'INVOICE_EARN', t."customerPointsEarned",
       sum(t."customerPointsEarned") OVER (PARTITION BY t."customerId" ORDER BY t."createdAt", t.id),
       t.id, t."createdAt"
FROM "LoyaltyTransaction" t;
UPDATE "CustomerProfile" p SET "pointsBalance" = x.total
FROM (SELECT "customerId", sum("customerPointsEarned") total FROM "LoyaltyTransaction" GROUP BY 1) x
WHERE x."customerId" = p."userId";

-- Cash requests (settled and pending) and digital product redemptions.
INSERT INTO "CashRedemptionRequest" (id, "customerId", "pointsRequested", "pointValueSypSnapshot", "cashValueSyp", status, "settledAt", "createdAt")
SELECT gen_random_uuid(), "userId", 100 + (row_number() OVER ()) % 50, 3.5000,
       floor((100 + (row_number() OVER ()) % 50) * 3.5),
       CASE WHEN (row_number() OVER ()) % 3 = 0 THEN 'PENDING' ELSE 'SETTLED' END::"CashRequestStatus",
       CASE WHEN (row_number() OVER ()) % 3 = 0 THEN NULL ELSE now() END,
       now() - interval '3 days'
FROM "CustomerProfile" LIMIT 90;
INSERT INTO "DigitalProduct" (id, name, "costInPoints", "updatedAt") VALUES (gen_random_uuid(), 'رصيد 5000', 1500, now());
INSERT INTO "ProductRedemption" (id, "customerId", "productId", "pointsCostSnapshot", "phoneNumber", status, "createdAt")
SELECT gen_random_uuid(), p."userId", d.id, 1500, '0991234567', 'FULFILLED', now() - interval '2 days'
FROM (SELECT "userId" FROM "CustomerProfile" LIMIT 40) p CROSS JOIN "DigitalProduct" d;

-- Settlements: settled monthly ones for the older invoices, open cycles.
INSERT INTO "MerchantSettlement" (id, "storeId", "periodStart", "periodEnd", "transactionCount", "totalSalesSyp", "commissionDueSyp", status, "settledAt", kind, "updatedAt")
SELECT gen_random_uuid(), t."storeId", date_trunc('month', t."createdAt"),
       date_trunc('month', t."createdAt") + interval '1 month',
       count(*), sum(t."amountSyp"), sum(t."commissionAmountSyp"),
       CASE WHEN date_trunc('month', t."createdAt") < date_trunc('month', now()) THEN 'SETTLED' ELSE 'OPEN' END::"SettlementStatus",
       CASE WHEN date_trunc('month', t."createdAt") < date_trunc('month', now()) THEN now() ELSE NULL END,
       'MONTHLY', now()
FROM "LoyaltyTransaction" t GROUP BY t."storeId", date_trunc('month', t."createdAt");

-- An earlier broadcast and its inbox rows (no expiresAt column yet).
INSERT INTO "NotificationBroadcast" (id, "idempotencyKey", title, body, status, "recipientCount", "sentCount", "createdByUserId", "completedAt")
SELECT gen_random_uuid(), 'rehearsal-broadcast-1', 'عرض', 'نص', 'SENT', 400, 400, id, now() FROM "User" WHERE role = 'ADMIN';
INSERT INTO "CustomerNotification" (id, "userId", "broadcastId", title, body, "createdAt")
SELECT gen_random_uuid(), p."userId", b.id, b.title, b.body, now() - interval '2 hours'
FROM "CustomerProfile" p CROSS JOIN "NotificationBroadcast" b;

COMMIT;
