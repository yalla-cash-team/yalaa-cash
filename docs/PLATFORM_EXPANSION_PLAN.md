# Yalla Cash — Platform Expansion Plan (6 phases)

Status: approved 2026-12-15, executed autonomously on the local branch
`feature/platform-expansion`. Nothing is pushed, deployed, migrated on
production, published or sent to real users. The Google Play release that was
prepared earlier (Customer 1.1.6+21) is independent of this work.

## 0. Audit summary (what already exists)

| Area | Existing | Reused for |
|---|---|---|
| Customer profile | `GET /admin/customers/:id`, `/transactions`, `/points-ledger` (read-only, commit c283898) | Phase 1 profile |
| Points ledger | `PointsLedgerEntry` written by every balance change | Phase 1 ledger, Phase 2 balance reconciliation |
| Purchases | `LoyaltyTransaction` with snapshots: rate, commission, customer share, platform revenue, point value, **merchantAccountId** | Phases 1, 2, 5 (employee attribution already recorded from the session) |
| Several accounts per store | `MerchantAccount` (many per store, `displayLabel`, `isActive`) | Phase 5 hierarchy |
| Settlements | `MerchantSettlement` (CYCLE / MONTHLY, OPEN / SETTLED) | Phase 2 outstanding vs settled, Phase 5 requests |
| Broadcasts | `NotificationBroadcast` + inbox `CustomerNotification` (unique per broadcast and customer, `readAt`) + FCM with stale-token cleanup + idempotency key | Phase 3 campaigns (same inbox, same push path) |
| Push open | Published Customer app calls `openNotificationFromPush(broadcastId)`, which marks the inbox row read | Phase 3 "opened" statistics work with the **published** app |
| Admin users | `User.role = ADMIN` + `AdminProfile` (display name) | Phase 4 staff accounts |
| Audit | `LoyaltyAuditLog` (membership only) | Pattern for Phase 4 `AdminAuditLog` |
| Background work | `MembershipSyncService` interval tick | Pattern for the Phase 3 scheduler |
| Feature switches | `DiscoverySettings` single row | Pattern for `PlatformFeatures` |
| Offers | `StoreOffer` (Admin-managed) | Phase 6 personalised offers |
| Referral | Share reward (`ShareRewardClaim`) | Preserved, not rebuilt |

Not existing: admin roles/permissions, admin audit log, customer notes,
segmentation, reconciliation, alerts, XLSX exports, scheduled/targeted
campaigns, merchant roles, settlement requests, merchant inbox, app analytics,
store ratings.

## 1. Principles

* Additive, backward-compatible migrations only (new tables, nullable or
  defaulted columns, new enum values). No column is dropped or renamed.
* Every financial figure is read from stored values (amount, commission,
  customer share, platform revenue, snapshots). Nothing historical is
  recomputed with current settings. Reconciliation *checks* stored rows
  against the existing formula using the row's own stored rate.
* Alerts never change data: no freezing, balance changes or deletions.
* Published apps keep working: existing merchant accounts become `OWNER`
  (exactly today's behaviour); new customer/merchant features stay behind
  `PlatformFeatures` flags that are **off** by default.
* Permissions are enforced by the backend. Admin routes without an explicit
  permission are restricted to Super Admin (fail closed).

## 2. Phases

### Phase 1 — Customer management and CRM (Admin + backend only)

| Feature | Status | Work |
|---|---|---|
| Profile, purchases, ledger, cash/product history, stores | Done (c283898) | Link from CRM list |
| Duplicate account detection | Missing | Read-only: same normalised name in the same governorate, or same phone digits in a different format. No merge/delete. |
| Never purchased | Missing | Segment `NEVER` |
| Internal notes (author, date) | Missing | Table `CustomerNote` |
| Search/filter/sort/pagination | Client-side only | `GET /admin/crm/customers` server-paged |
| Segmentation (never / low / high) + declining | Missing | Computed from `LoyaltyTransaction` on every request (always current). Thresholds in `CrmSettings` (configurable). |

**Proposed thresholds (configurable in Admin → Settings, owner may change):**
evaluation period 90 days; "high frequency" = at least 4 purchases in the
period; "low frequency" = at least one purchase ever and fewer than 4 in the
period; "declining" = at least 2 purchases in the previous period of equal
length and the current period has at least 50 % fewer purchases.
GPS proximity is never treated as a visit: only recorded purchases count.

DB: `CustomerNote`, `CrmSettings` (single row). API: `GET /admin/crm/segments`,
`GET /admin/crm/customers`, `GET /admin/crm/duplicates`,
`GET|POST|DELETE /admin/customers/:id/notes`, `GET|PATCH /admin/crm/settings`.
Acceptance: counts equal the number of listed customers; adding a purchase
moves a customer between segments without any manual step.

### Phase 2 — Financial control and reporting (Admin + backend only)

* `GET /admin/finance/summary?from&to` — sales, total commission, customer
  rewards (customer share), platform income, outstanding receivables
  (commission of purchases not covered by a SETTLED settlement), settled
  amounts. Each figure is a sum of stored columns.
* `GET /admin/finance/timeseries?granularity=day|week&from&to` — daily and
  weekly reports.
* `GET /admin/finance/stores?from&to` — ranking by sales, platform income per
  store; `GET /admin/finance/stores/monthly?months=6` — monthly comparison.
* `GET /admin/finance/reconciliation` — (a) customer balance vs ledger sum,
  (b) each purchase checked against the existing formula with its own stored
  rate (`round(amount × rate / 100)`, `round(commission / 2)`, remainder),
  (c) purchase points vs its `INVOICE_EARN` ledger entry, (d) settlement rows
  vs the purchases in their period.
* Alerts: `FinancialAlert` table (kind, fingerprint unique, details, status
  OPEN / DISMISSED / CONFIRMED, reviewer). Detection (on demand and every
  hour): possible duplicate purchases (same customer, store and amount within
  a configurable window), unusually large purchases (configurable amount),
  bursts (many purchases by one customer in a short window), reconciliation
  mismatches. Review only.
* XLSX: `GET /admin/finance/export.xlsx?report=…` using `exceljs`
  (new backend dependency, MIT).

DB: `FinancialAlert`, thresholds in `CrmSettings` (shared single row).

### Phase 3 — Marketing and notification center (Admin + backend; works with published Customer app)

* Campaigns reuse `NotificationBroadcast` (new nullable columns: `audience`
  JSON, `scheduledAt`, `cancelledAt`, `kind`; enum `BroadcastStatus` gains
  `SCHEDULED`, `SENDING`, `CANCELLED`). Existing history and the "all
  customers" broadcast keep working.
* Audience: all, one customer, cities, segments (never/low/high/declining),
  any combination; resolved by the server, de-duplicated, only active,
  non-deleted customers. Preview endpoint returns the recipient count.
* Delivery: inbox rows first (one per customer per campaign, unique), then
  push to those customers' registered devices only (respects OS permission
  and the existing token clean-up). No new customer preference center.
* Scheduling: background tick claims due campaigns atomically
  (`SCHEDULED → SENDING` with a conditional update), so two instances never
  send the same campaign. Cancel only while `SCHEDULED`.
* Statistics: recipients; inbox delivered; push accepted / failed (FCM
  accepted ≠ shown on screen — labelled as such); opened = inbox row read
  (push tap or inbox); conversion = recipients with a recorded purchase within
  N days after sending (default 7, documented as association, not causation).
* Proximity notifications, combined proximity alerts and the activation
  banner are untouched.

### Phase 4 — Admin staff and security (Admin + backend)

* `AdminProfile` gains `role` (`SUPER_ADMIN`, `FINANCE`, `MARKETING`,
  `SUPPORT`, `STORE_MANAGER`, `READ_ONLY`; existing admins = `SUPER_ADMIN`),
  `extraPermissions` and `isOwner` (the oldest admin, protected).
* Permission catalogue (`admin-permissions.ts`) and `@RequirePermission`
  guard on every admin route; unannotated admin routes need Super Admin.
* Staff management (Super Admin): create with temporary password, change role
  / permissions, deactivate, reset password. The owner and the last active
  Super Admin cannot be demoted or deactivated; nobody changes their own role.
* `AdminAuditLog`: actor, action, entity, before/after, reason, result.
  Written automatically for every admin write (interceptor, secrets removed)
  and enriched with before/after for points, settlements, account changes,
  campaigns and permission changes.

### Phase 5 — Multi-account merchant (backend + Merchant app; compatible)

* `MerchantAccount.role` (`OWNER`, `CASHIER`, `EMPLOYEE`; existing rows =
  `OWNER`), `permissions` (e.g. `reports.store`, `export.store`).
* Purchases already store `merchantAccountId` from the authenticated session;
  the client can never set it.
* Owner: team management (create/deactivate/reset employees, max per store
  in settings), store totals, per-employee sales/count/commission, date
  filters, exports. Cashier/employee: own transactions and report only,
  unless the owner grants `reports.store`.
* Store totals are always summed over the store's purchases once (never by
  adding per-employee totals). Settlements stay per store.
* `MerchantSettlementRequest` (request / acknowledged / closed); a request
  never marks anything paid. `MerchantNotification` inbox for settlement
  updates. Merchant-created offers are not added.
* Flag `merchantTeams` gates the new merchant endpoints/screens.
* Simplified Merchant app (2026-12-15, owner request): the app no longer shows
  team performance, settlements, settlement requests, exports or a
  notifications tile. Owners get "الحسابات المرتبطة بالمحل" (accounts with
  their role, add/edit/reset there); tapping an account lists its sales of
  the current Damascus month not yet covered by a completed settlement
  (`GET /merchant/team/:accountId/open-transactions`, owner and own store
  only). A request removes nothing; nothing is deleted. Every account gets a
  header bell (unread dot, opening hides the item). The backend endpoints for
  settlements, requests and exports stay, used by Admin.
* Merchant redesign (2026-12-15, owner request): home holds only the store
  name, bell, summary, "عملية جديدة" and recent sales. The summary is one
  primary card (العمولة المستحقة) plus count / sales / rate tiles, labelled
  "العمليات غير المسوّاة" with the date of the last settlement. Linked
  accounts moved to the owner's menu; cashier and employee both show as
  "موظف" and new accounts are created as EMPLOYEE.
* Summary fix: the default merchant summary and the per-account list now use
  the same rule as Admin `settleStore` (shared `unsettledPurchaseFilter`):
  sales after the last completed CYCLE settlement, minus completed MONTHLY
  periods. Before, a monthly settlement completed after its month ended hid
  later, uncovered sales. `GET /merchant/me` returns `summary.unsettledSince`.

### Phase 6 — Customer app (backend + Customer app; behind flags)

* `AppEvent` (customer, event name from an allow-list, screen, store/offer/
  campaign ids, client event id unique for de-duplication, time). No
  coordinates, free text, passwords or codes. `POST /customer/events` batch;
  admin aggregates from the first recorded event only.
* Notification opens: `notification_open` event with the campaign id, unique
  per customer and campaign; app launches are `app_open`.
* `StoreRating` (customer, store, 1–5, unique pair; allowed only after a
  recorded purchase at that store). Admin statistics.
* Personalised offers: `GET /customer/offers/for-you` ranks existing active
  offers by the customer's purchase stores and city; `StoreOffer.audience`
  (segments) lets the Admin target offers. Prices and rewards unchanged.
* Flags: `analytics`, `storeRatings`, `personalizedOffers` (off).
* Privacy policy and Data Safety drafts updated (not published).

* Customer corrections (2026-12-15, owner request): the interface is back to
  clear Modern Standard Arabic (the colloquial wording was replaced string by
  string, including ratings, offers for you, rewards progress and the default
  location-alert texts in the backend, shared package and Android code; the
  formal QR instruction is restored). The wallet tabs now show only the
  selected list (transactions / cash requests / product requests), each with
  its own scroll position and a compact empty card; the active tab is a
  filled brand pill. The stores map never pairs a governorate with another
  governorate's city.

### Notification system fixes (added 2026-12-15; part of Phase 3)

Causes found:
* The unread count included every unread inbox row forever (no expiry), so
  a customer who never opened old broadcasts kept a badge permanently.
* Android's launcher badge counts pushes left in the system tray; reading
  in the app never removed them.
* After signing in to another account on the same device, the previous
  account's inbox stayed in memory until the reload finished, and the
  inbox query had no registration-date guard.

Fixes:
* `CustomerNotification.expiresAt` (migration `20261216010000_inbox_expiry`,
  one nullable column, no backfill). Broadcast copies expire 24 h after
  delivery; legacy rows (NULL) expire 24 h after `createdAt`.
* List and badge share one visibility rule: unread, not expired, delivered
  at or after the account's registration. Expiry hides; it never deletes,
  so campaign statistics and every business record are kept.
* `expiresAt` is an additive response field: the published app ignores it,
  and the server-side filtering already fixes its badge.
* New app: account switch, expired session and logout clear the inbox
  and drop late answers; expired items are dropped locally (timer within
  the hour, otherwise on resume, push or refresh); tray pushes from
  Firebase are cleared once nothing is unread (nearby-store notifications
  untouched).
* Marketing pushes go only to active customers.

## 3. Order and compatibility

1 → 2 → 4 → 3 → 5 → 6. Phases 1–4 need no app update. Phase 5 keeps the
published Merchant app working (owners unchanged). Phase 6 needs a new
Customer app build; the server ignores nothing it did before.

## 4. Migration and rollback

Production runs the first 26 migrations (up to
`20261215000000_account_deletion`). The expansion adds seven, all additive.
None of them contains an UPDATE or DELETE.

| Migration | Adds | Rollback (`down.sql`) |
|---|---|---|
| `20261216000000_crm_finance` | `CustomerNote`, `InsightSettings`, `FinancialAlert`, enum `FinancialAlertStatus` | drops them |
| `20261216010000_inbox_expiry` | `CustomerNotification.expiresAt` (nullable; older rows expire 24 h after `createdAt` at read time, no backfill) | drops the column |
| `20261216020000_admin_staff_audit` | `AdminProfile.staffRole` (default `SUPER_ADMIN`, so existing admins keep full access), `extraPermissions`, `AdminAuditLog`, enum `AdminStaffRole` | drops them |
| `20261216030000_campaigns` | `BroadcastStatus` values `SCHEDULED`/`SENDING`/`CANCELLED` (`IF NOT EXISTS`), nullable audience/schedule columns on `NotificationBroadcast` | marks unsent campaigns `FAILED`, drops the columns; the enum values stay (unused) |
| `20261216040000_merchant_teams` | `MerchantAccount.role` (default `OWNER`, so existing accounts stay owners), `createdByUserId`, `MerchantSettlementRequest`, `MerchantNotification`, two enums | drops them |
| `20261216050000_customer_engagement` | `StoreOffer.audienceSegments` (default empty), `FeatureFlag` (all off), `AppEvent`, `StoreRating` | drops them |
| `20261216060000_analytics_retention` | `AppEventDailyStat` (anonymous daily totals) and an index on `AppEvent.occurredAt`; the backend job keeps detailed events 90 days | drops them |

**Rehearsal:** run `bash scripts/rehearsal/rehearse-platform-expansion.sh` from `backend/nestjs`. It starts its own throwaway `postgres:16-alpine` container on 127.0.0.1:55434 and removes it at the end, so it never connects to an existing database. Steps:
1. Apply the 26 production migrations.
2. Load synthetic data: 400 customers, 12 stores, 6,000 invoices, the ledger, cash and product requests, monthly settlements and a broadcast with inbox rows.
3. Take checksums: counts, sums and an md5 over every financial column of transactions, ledger, balances, cash requests, redemptions, settlements, stores, settings, merchant accounts and the inbox.
4. Run `prisma migrate deploy`, compare the checksums and check drift against `schema.prisma`.
5. Run each `down.sql` in reverse order. Compare the checksums, and compare the schema with the production schema dump.
6. Migrate again.

Result on 2026-12-15:
- Checksums were identical after migrate, after rollback and after re-migrate.
- There was no drift.
- After rollback, the schema matched production except for the three unused `BroadcastStatus` values.
- Re-migrating after a rollback first failed on those enum values. It was fixed with `ADD VALUE IF NOT EXISTS`; that migration has never been deployed.

**Production order (needs the owner's approval):**
1. Take a Neon backup or branch.
2. Run `prisma migrate deploy`.
3. Deploy the API.
4. Publish the Admin.
5. Switch on flags only after the policy update (see `docs/PRIVACY_AND_DATA_SAFETY_PLATFORM_EXPANSION.md`).

To roll back:
1. Roll the API back first.
2. Run the `down.sql` files newest-first.

Production data is still experimental test data, so restoring the backup is also acceptable.

## 5. Tests

Backend unit + HTTP (guards, validation, permissions, cross-store isolation)
and real-PostgreSQL integration (segments, reconciliation, duplicates,
scheduler claim, attribution, migration checksums); Flutter widget tests for
every new page; release web build of the Admin.
