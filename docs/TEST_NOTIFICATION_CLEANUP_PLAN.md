# Test notifications before the launch

A plan only. Nothing has been deleted or changed.

## What the code does

- The inbox is account-specific. Each customer has their own
  `CustomerNotification` rows, and every query is limited to the signed-in
  customer.
- An Admin notification creates one row for each customer who is active at the
  moment of sending.
- **A customer who registers later does not see earlier notifications.** A
  test against real PostgreSQL proves this
  (`test/integration/proximity.pg.spec.ts`, last test).
- Accounts that existed when a test was sent still have it in their inbox.
- Nearby-store notifications are shown by the phone only and never enter the
  inbox.

## The remaining risks

1. **The next test notification.** Admin has no test audience: "send" always
   goes to every active customer and every registered phone. After the launch a
   test would reach real customers.
2. Real customers who already have an account keep the old tests in their inbox.

## Rules until the launch

- Send test notifications only on a local or staging backend with its own
  database. Never from the production Admin panel.
- Recommended separate task: a "test recipients" option in Admin that sends to
  chosen accounts only, and a confirmation that shows the number of recipients.

## Cleanup, when the owner approves it

Only inbox copies of confirmed test broadcasts are concerned. Wallets, points,
transactions, settlements, customers and device tokens are never touched.

1. Take and verify a fresh backup.
2. List all broadcasts, read-only: id, date, title, number of recipients.
3. The owner marks each one as "test" or "real". Titles alone do not decide it.
4. Export the marked broadcasts and their inbox rows to a file, for a restore.
5. In one transaction, delete only the `CustomerNotification` rows whose
   `broadcastId` is in the approved list. Compare the deleted number with step
   2 and roll back on any difference.
6. Keep the `NotificationBroadcast` rows as a record of what was sent. Deleting
   them first would leave the inbox copies behind without their link, because
   the database sets `broadcastId` to null.
7. Check the row counts of all other tables before and after, then check one
   inbox in the app.

A milder alternative is to mark those rows as read. They stay visible but no
longer count on the bell.
