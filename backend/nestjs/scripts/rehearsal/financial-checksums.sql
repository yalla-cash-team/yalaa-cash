-- Financial checksums used before/after the migration rehearsal. Each line
-- is a stable text value: counts, sums and an md5 over every financial
-- column in a fixed order. Only columns that exist in the production schema.
SELECT 'transactions' AS k, count(*)::text || ' ' || coalesce(sum("amountSyp"), 0) || ' ' ||
       coalesce(sum("commissionAmountSyp"), 0) || ' ' || coalesce(sum("platformRevenueSyp"), 0) || ' ' ||
       coalesce(sum("customerShareSyp"), 0) || ' ' || coalesce(sum("customerPointsEarned"), 0) || ' ' ||
       md5(coalesce(string_agg(id || ':' || "storeId" || ':' || "customerId" || ':' || "merchantAccountId" || ':' ||
           "amountSyp" || ':' || "commissionRateSnapshot" || ':' || "commissionAmountSyp" || ':' ||
           "platformRevenueSyp" || ':' || "customerShareSyp" || ':' || "pointValueSypSnapshot" || ':' ||
           "customerPointsEarned" || ':' || "createdAt", ',' ORDER BY id), '')) AS v
FROM "LoyaltyTransaction"
UNION ALL
SELECT 'ledger', count(*)::text || ' ' || coalesce(sum("pointsDelta"), 0) || ' ' ||
       md5(coalesce(string_agg(id || ':' || "customerId" || ':' || "entryType" || ':' || "pointsDelta" || ':' ||
           "balanceAfter" || ':' || coalesce("transactionId"::text, '-'), ',' ORDER BY id), ''))
FROM "PointsLedgerEntry"
UNION ALL
SELECT 'balances', count(*)::text || ' ' || coalesce(sum("pointsBalance"), 0) || ' ' ||
       md5(coalesce(string_agg("userId" || ':' || "pointsBalance" || ':' || "pointRemainderSyp", ',' ORDER BY "userId"), ''))
FROM "CustomerProfile"
UNION ALL
SELECT 'cash_requests', count(*)::text || ' ' || coalesce(sum("cashValueSyp"), 0) || ' ' ||
       md5(coalesce(string_agg(id || ':' || "pointsRequested" || ':' || "cashValueSyp" || ':' || status, ',' ORDER BY id), ''))
FROM "CashRedemptionRequest"
UNION ALL
SELECT 'redemptions', count(*)::text || ' ' || coalesce(sum("pointsCostSnapshot"), 0) || ' ' ||
       md5(coalesce(string_agg(id || ':' || "pointsCostSnapshot" || ':' || status, ',' ORDER BY id), ''))
FROM "ProductRedemption"
UNION ALL
SELECT 'settlements', count(*)::text || ' ' || coalesce(sum("totalSalesSyp"), 0) || ' ' ||
       coalesce(sum("commissionDueSyp"), 0) || ' ' ||
       md5(coalesce(string_agg(id || ':' || "storeId" || ':' || "periodStart" || ':' || "periodEnd" || ':' ||
           "transactionCount" || ':' || "totalSalesSyp" || ':' || "commissionDueSyp" || ':' || status || ':' || kind,
           ',' ORDER BY id), ''))
FROM "MerchantSettlement"
UNION ALL
SELECT 'stores', count(*)::text || ' ' ||
       md5(coalesce(string_agg(id || ':' || "commissionRate" || ':' || "isActive", ',' ORDER BY id), ''))
FROM "Store"
UNION ALL
SELECT 'settings', md5(coalesce(string_agg("pointValueSyp" || ':' || "minCashWithdrawalSyp" || ':' || "shareRewardPoints", ','), ''))
FROM "PlatformSettings"
UNION ALL
SELECT 'merchant_accounts', count(*)::text || ' ' ||
       md5(coalesce(string_agg(id || ':' || "userId" || ':' || "storeId" || ':' || "isActive", ',' ORDER BY id), ''))
FROM "MerchantAccount"
UNION ALL
SELECT 'inbox', count(*)::text || ' ' ||
       md5(coalesce(string_agg(id || ':' || "userId" || ':' || coalesce("broadcastId"::text, '-') || ':' || coalesce("readAt"::text, '-'), ',' ORDER BY id), ''))
FROM "CustomerNotification"
ORDER BY 1;
