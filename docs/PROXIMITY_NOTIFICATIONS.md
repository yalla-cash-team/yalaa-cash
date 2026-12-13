# Nearby-store notifications ("تنبيهات المتاجر القريبة")

An Android notification when a customer comes within about 150 m of a
participating store, also while the app is closed. Off until the customer
switches it on. Customer app for Android only; other platforms do not show the
feature.

## How it works

1. An administrator writes the notification of each store (Admin: المحلات →
   إشعارات القرب) and switches it on. The store needs coordinates.
2. Phones read `GET /proximity-alerts`. The answer is the same for everybody.
   The request carries no account and no position.
3. Each phone registers Android geofences (Google Play services) around those
   stores. Play services wakes the app's native code when one is crossed. No
   Flutter engine and no foreground service run in the background.
4. `ProximityRules.kt` decides on the phone whether to notify.

The customer's position never leaves the phone through Yalla Cash, and the
phone never contacts the server because of a place it is at.

### Rules

| Rule | Value |
| --- | --- |
| Arrival | about 150 m |
| Ready again | beyond 300 m, or on the next calendar day |
| Per day | at most 3 notifications (the phone's calendar day) |
| Per store | at least 6 hours apart |
| Several stores | stores within 150 m of the customer share one notification; a store reached within 15 minutes is added to the one still shown, without a sound |
| Blocked by a limit | the visit is used up, so no late notification follows |
| Stored texts without a connection | not used after 48 hours |
| A text linked to an offer | not used after the offer ends, also offline |
| On screen | at most 4 hours, or until the linked offer ends |

### Several stores at once

When several stores are near at once, one notification names them all. Its
text is written in Admin, under "بانر تفعيل تنبيهات المتاجر القريبة" →
"الإشعار المجمّع لعدة متاجر". The page has a live preview for 2 and 5 stores and
a button that restores the default. Each store's own text is used only when it
is the single store of a notification.

| Placeholder | Becomes |
| --- | --- |
| `{stores}` | up to four store names joined with "، ", then " وغيرها" |
| `{count}` | "متجران", "3 متاجر" … "10 متاجر", "11 متجراً" |

- **Default**: title "{count} بالقرب منك", text "{stores}. اضغط لتشوف المتاجر
  والعروض القريبة.".
- **Validation**: the server, the Admin page and the phone apply the same rules.
  - Only these two placeholders, with no other braces.
  - `{stores}` must be in the title or the text.
  - Title 2–80 characters, text 2–240.
- **Rendering**: the phone fills the placeholders in one pass, so a store name
  is never read as a placeholder.
- **Fallback**: a phone that gets no usable text, for example from an older
  server, uses the default.
- **Rules**: unchanged. 150 m, 300 m, the next day, 3 a day and 6 hours per
  store apply as for one store, and the notification counts once.

Tapping it opens the store's page. With several stores it opens the list of
nearby stores in their city, with these stores first; the customer's saved city
does not change.

### Customer's choice

- The banner and the settings page are the only entry points. The banner opens
  the settings page and never asks for a permission.
- Order: explanation → notifications → precise location → second explanation →
  "Allow all the time".
- Any refusal ends the flow. The banner then disappears for good, and the
  settings page stays available.
- Signing out stops the notifications. The same customer continues after
  signing in again. A different customer on the same phone starts with the
  feature off.

## API

| Endpoint | Who | Purpose |
| --- | --- | --- |
| `GET /proximity-alerts` | public | `{enabled, banner, combined, stores[]}` |
| `GET /proximity-alerts/banner/image` | public | banner picture |
| `GET`, `PUT /admin/proximity-banner` | admin | texts and switch |
| `POST`, `DELETE /admin/proximity-banner/image` | admin | picture (1200×360, up to 300 KB) |
| `GET`, `PUT /admin/stores/:storeId/proximity-alert` | admin | one store's notification |
| `GET`, `PUT`, `DELETE /admin/proximity-combined` | admin | text for several stores; `DELETE` restores the default |

Merchants have no endpoint. Migration `20261213200000_proximity_alerts` adds
three tables, and `20261214000000_proximity_combined_alert` adds one
single-row table. Neither changes anything that exists. Everything in them starts
switched off. An app on a server without these endpoints simply does not offer
the feature.

## Emergency stop

Switching off "خريطة المحلات القريبة" in Admin makes the answer
`{enabled: false}`. A phone stops when it next reads it:

- the next time the app is opened, or
- at the scheduled refresh, about every 6 hours, when the phone is online.

Android may delay the scheduled refresh. **A phone without a connection keeps
the last settings for up to 48 hours**, then stops by itself. There is no
faster way to reach an offline phone.

## Limits to expect

Never promise customers immediate or guaranteed notifications.

- Android normally reports an arrival within a few minutes. Google documents up
  to about 6 minutes when the phone was standing still. A fast drive past a
  store can be missed.
- Google Play services are required. Phones without them show "غير متاحة على
  هذا الهاتف". This includes newer Huawei phones and may include some imported
  phones in Syria.
- Accuracy depends on Wi-Fi and mobile network location. Where Google has
  little of that data, arrivals are reported later or less exactly. **This has
  to be measured on real phones in Syria.**
- "Force stop" in Android's settings ends everything until the app is opened
  again. Battery savers of Xiaomi, Oppo, Vivo, Huawei and Samsung can have the
  same effect.
- Geofences are lost when the phone restarts, the app is updated, or location
  is switched off. They are registered again after a restart and an update, and
  by a retry that starts 15 minutes after location was lost.
- When the customer takes a permission away, nothing is sent and the settings
  page and side menu say that it does not work. After it is given back, the
  geofences are registered again at the next app open or scheduled refresh.
- Right after registration Android first has to learn where the phone is. An
  arrival during those minutes is not reported.
- At most 100 geofences per app. With more than 99 stores the nearest 99 are
  watched, and the choice is renewed when the customer leaves the area.

## Google Play

Sources: [background location](https://support.google.com/googleplay/android-developer/answer/9799150),
[precise location](https://support.google.com/googleplay/android-developer/answer/17033915).

**Approval is not certain.** Google allows background location only for core
functionality with a significant benefit to users. It lists "ads or offerings"
among the minimal benefits and writes that background access "solely for the
purpose of ads will be denied".

To improve the chances:

- Present the feature as finding the participating partner stores where points
  are earned and used, and not as advertising. The store listing has to
  describe it as a main feature.
- Prefer notification texts such as "متجر مشارك قريب منك، اجمع نقاطك" over
  purely promotional ones.
- Be ready for a refusal. The rest of the app works without this feature. A
  release without `ACCESS_BACKGROUND_LOCATION` could only notify while the app
  is in use, which is a separate decision for the owner.

Needed before any upload to a Play track. Google reviews closed and open
testing as well; whether internal testing is exempt is not stated.

1. Play Console → App content → Sensitive app permissions → Location
   permissions. Declare this one feature only.
2. A video of about 30 seconds on an Android phone: the in-app explanation, the
   Android permission screens, and a notification arriving with the app closed.
3. The precise-location declaration, available since December 2026 and
   mandatory from 27 January 2027.
4. The updated privacy policy, online and linked in the listing and in the app.
5. The data safety form, checked against the new behaviour.
6. The in-app explanation also in the app description and on the website.

Google wants the explanation "in normal usage" and not only inside a settings
menu. It appears directly before Android's question, and the Home banner leads
to it, but a reviewer may still object.

## Privacy policy: draft, not published

`docs/privacy-policy/index.html` and `landing-page/privacy/index.html` say that
the app does not request precise or approximate location. That becomes untrue
with the first release that contains this feature. Publish the change together
with that release, after a legal review.

Remove both location lines from section 5 in each language, and add:

> **Location (optional).** If you turn on nearby-store notifications, Yalla
> Cash uses your device's precise location to notify you when you are near a
> participating store, even when the app is closed or not in use. The
> comparison is made on your phone. Yalla Cash does not receive or store your
> location and does not share it with stores. Google Play services on your
> phone determines the location under Google's own terms. The feature is off by
> default. You can turn it off in the app's settings or remove the permission
> in Android at any time. The rest of the app works without it.

> **الموقع الجغرافي (اختياري).** إذا فعّلت تنبيهات المتاجر القريبة، يستخدم
> تطبيق Yalla Cash الموقع الدقيق لجهازك لتنبيهك عند اقترابك من متجر مشارك،
> حتى عندما يكون التطبيق مغلقًا أو غير مستخدم. تتم المقارنة على هاتفك. لا
> يستلم Yalla Cash موقعك ولا يحفظه ولا يشاركه مع المتاجر. تحدد خدمات Google
> Play على هاتفك الموقع وفق شروط Google. الميزة متوقفة افتراضيًا، ويمكنك
> إيقافها من إعدادات التطبيق أو سحب الإذن من إعدادات الهاتف في أي وقت، وتعمل
> باقي ميزات التطبيق بدونها.

## Release order

Each step needs the owner's approval.

1. Back up the database, then apply both migrations.
2. Deploy the backend. Nothing changes for customers.
3. Release Admin. Enter coordinates and notification texts, and leave the
   switches off.
4. Test the new customer version on real phones in Syria.
5. Publish the privacy policy, submit the declarations and publish the app.
6. Switch on a few stores, then the banner.

## Tests

- Backend: `test/proximity-*.spec.ts` and, with a disposable PostgreSQL,
  `test/integration/proximity.pg.spec.ts`.
- Rules on the phone: `./gradlew :app:testDebugUnitTest` in
  `apps/yalla_cash_customer/android`.
- Screens: `test/proximity_test.dart` (customer) and
  `test/proximity_admin_test.dart` (admin).
- By hand: `adb logcat -s YcProximity` shows registrations and decisions. It
  never prints a position.
- Checked on an Android 15 emulator with Google Play services and a local
  backend, 2026-12-13: every case below with the app process ended, unless
  noted. One store, several stores, ready again beyond 300 m, 6 hours per store,
  3 a day, text edited in Admin, emergency stop and start again through the
  scheduled refresh, blocked notifications, restart of the phone, update of the
  app. With the app on screen: arrival, permission taken away and given back,
  signing out. Arrivals were reported within about 12 seconds because another
  app kept the location running; **real phones will be slower**.
- Admin text for several stores, checked on the same emulator on 2026-12-13.
  The text was saved through the Admin endpoint, then the app process was
  ended and two stores were reached. The phone showed "متجران من يلا كاش حولك"
  with both names in the text, and the notification counted once.
