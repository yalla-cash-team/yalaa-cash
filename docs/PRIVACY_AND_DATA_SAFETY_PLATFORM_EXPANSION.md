# Privacy policy and Google Play Data Safety for the platform expansion

Status: **ready, not published.** The policy text is applied to both local copies, `docs/privacy-policy/index.html` and `landing-page/privacy/index.html`. The copies are identical and dated 15 December 2026. Nothing is pushed, and nothing has changed in the Play Console.
Branch: `feature/platform-expansion` (local).

## 1. What changed in the policy, and why

The policy published on 14 December 2026 contains four statements that the new features would make untrue. The updated policy replaces them:

| Old statement (section) | Feature | New text |
|---|---|---|
| "does not currently integrate advertising networks or analytics SDKs" (5); "We do not use … analytics tools" (6) | First-party usage analytics (`analytics` flag) | No third-party analytics SDKs. Yalla Cash records its own usage events, which never include location (sections 1, 4, 5, 6). |
| "Messages to all customers are the same for every customer." (6) | Campaigns to one customer, a city or governorate, or purchase segments | Messages go to all customers or to a group that Yalla Cash chooses (sections 4, 6). |
| "Your points and transaction history are used … not to target advertising." (6) | Segments and "عروض إلك" (`personalizedOffers`) | Explains that groups and offer order come from Yalla Cash purchase records only (section 4). |
| Section 1 did not list ratings or support notes | Store ratings (`storeRatings`), CRM notes | Both are added to section 1. |

Also added:
- **Section 6:** marketing inbox messages disappear after 24 hours. Messages sent before an account existed are never shown to it. Notification opens are recorded once each. Conversion is counted only in total.
- **Section 9:** usage events are kept 90 days, then only anonymous daily totals remain. Explains how ratings are kept.
- **Section 10:** account deletion also removes usage events, support notes, and the customer's name in the history of a campaign sent to them alone.
- **Section 4 (store scans):** cashier and employee accounts see the sales they registered.

## 2. Usage-event retention (implemented)

The owner decided on 15 December 2026 to keep detailed usage events for **90 days** and to keep anonymous totals after that.

- **Job.** `AnalyticsRetentionService` / `AnalyticsRetentionScheduler` (backend `src/engagement/analytics-retention.service.ts`). It runs 1 minute after the backend starts, then every 6 hours. `ANALYTICS_RETENTION=off` disables it.
- **What it does.** It works through whole Damascus days that are more than 90 days old, oldest first. For each day, one SQL statement deletes the detailed rows and adds them to `AppEventDailyStat`:
  - one total per event type;
  - one total per screen, store, offer and campaign;
  - for each total, the number of distinct customers.
- **What the totals keep.** No customer id, session, device, platform or app version.
- **Why nothing is counted twice or lost.** Deleting and counting happen in the same statement. A second run, or a second backend instance, finds nothing left to move. An event cannot arrive later for an archived day, because the API re-dates anything older than 7 days to the time it is received.
- **Reports.** The Admin usage summary and the campaign "notification taps" figure include the archived totals. For periods that include archived days, "active customers" is shown as a lower bound. Distinct customers cannot be added up across days.
- **Migration.** `20261216060000_analytics_retention` is additive. It adds the table and an index on `AppEvent.occurredAt`, and has a `down.sql`.
- **Tests.** `test/integration/engagement.pg.spec.ts` covers:
  - the Damascus day boundary and the cutoff instant;
  - re-runs are harmless;
  - the archive has no personal columns;
  - the summary includes archived days;
  - deleting a customer leaves the totals.

  `campaigns.pg.spec.ts` checks that archived taps are counted.

## 3. Google Play Data Safety (Customer app)

Declare a row only when the matching feature is switched on in production. Until then the current declaration stays correct.

| Play data type | Collected | Shared | Purposes | Optional? | Feature |
|---|---|---|---|---|---|
| App activity → **App interactions** | Yes | No | Analytics | No (server-side switch, no in-app opt-out) | `analytics` |
| App activity → **Other user-generated content** (store ratings) | Yes | No | App functionality | Yes | `storeRatings` |
| Financial info → **Purchase history** (already declared) | Yes | No | Add **Personalization** and **Developer communications** | No | segments, `personalizedOffers` |
| Location → **Approximate location** (the selected city or governorate; check the current answer) | Yes | No | Add **Personalization** and **Developer communications** | No | city campaigns, `personalizedOffers` |

Data-handling answers:
- **Encrypted in transit:** yes (HTTPS).
- **Users can request deletion:** yes, through the in-app path and the deletion page, which are both already declared.
- **Data shared with third parties for these features:** none.
- **Retention:** usage events 90 days, then anonymous totals only (policy section 9).

Not collected: precise location for analytics, typed text, passwords, OTP codes, the advertising ID.

## 4. Merchant app

Team accounts add cashier and employee sign-ins for a store. Each account stores an email address, a display label, a role, and the invoices it registered. If the Merchant app has its own Play listing, its Data Safety form must declare:
- **Personal info → Email address**, for Account management;
- **App activity → Other actions** (which account registered each sale), for App functionality.

None of this is shared with third parties.

## 5. Order of release

1. Publish both policy copies, which are already updated locally, together with or before the backend deploy that contains the migrations. A push is needed; the owner decides when.
2. Update the Data Safety form for each feature before switching it on.
3. Switch on the flags in Admin → Features (every change is audited). Segment, city and single-customer campaigns may be used from then on.
4. Until steps 1 and 2 are done, keep `analytics`, `storeRatings` and `personalizedOffers` off, and send campaigns to all customers only.
