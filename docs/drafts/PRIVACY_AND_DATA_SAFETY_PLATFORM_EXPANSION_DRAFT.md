# DRAFT: Privacy policy and Google Play Data Safety changes for the platform expansion

Status: **draft, not published**. Nothing in `docs/privacy-policy/`, `landing-page/privacy/` or the Play Console has been changed.
Branch: `feature/platform-expansion` (local).

## 1. Why the policy must change before some features are used

The published policy (last updated 14 December 2026) makes four statements that the new features would make untrue:

| Published statement (section) | Feature that conflicts | Until the new policy is published |
|---|---|---|
| "Yalla Cash also does not currently integrate advertising networks or analytics SDKs." (5) and "We do not use an advertising ID, advertising networks or analytics tools" (6) | First-party usage analytics (`analytics` flag) | Keep the `analytics` flag **off** |
| "Messages to all customers are the same for every customer." (6) | Campaigns to one customer, a city/governorate, or purchase segments (never, low, high, declining) | Send campaigns to **all customers** only |
| "Your points and transaction history are used to provide the loyalty points service (section 4), not to target advertising." (6) | Purchase segments for campaigns; "offers for you" (`personalizedOffers` flag) | Keep `personalizedOffers` **off**; no segment campaigns |
| Section 1 does not list ratings | Store ratings (`storeRatings` flag) | Keep `storeRatings` **off** |

The analytics, personalized offers and store ratings feature flags are all off by default. Campaigns to segments, cities or one customer are not behind a flag. The Admin campaign page allows them, so this is an operating rule until the policy is published.

## 2. Open decision for the owner

- **Usage-event retention.** There is no automatic purge of usage events yet. Account deletion does remove them. A period must be chosen before the policy text below can be completed. Placeholder: `[N months]`. Once decided, a purge job like the existing 30-day assistant log cleanup is a small change.

## 3. Proposed policy text (English)

### Section 1: add to "Information We Collect"
- Ratings you give to stores where you have made a purchase (1 to 5 stars).
- App usage events, if enabled: app opens, which main screen, store or offer you viewed, and which notification you opened, with the time, the app version and the platform (Android/iOS/web). We do not record what you type, your passwords or verification codes, your contact details or your location.
- Notes written by our support team about requests you make to us.

### Section 4: add to "How We Use Information"
- Understand which parts of the app are used, so that we can improve it (usage events above). Usage events are stored on our own servers. They are not sent to any analytics or advertising company, and they are not used to build advertising profiles.
- Show the average rating of each store. Stores and other customers see only the average and the number of ratings, never who gave a rating.
- Choose which existing Yalla Cash offers to show you first under "Offers for you", based on stores you have bought from and your selected city and governorate.
- Send some promotional notifications only to a group of customers: customers in a city or governorate, or groups based on purchase activity in Yalla Cash (no purchases yet, few purchases, many purchases, purchases slowing down). These groups are calculated from your Yalla Cash purchase records only.

### Section 5: replace the sentence "Yalla Cash also does not currently integrate advertising networks or analytics SDKs."
> Yalla Cash does not integrate advertising networks or third-party analytics SDKs. The app usage events described in sections 1 and 4 are recorded by Yalla Cash itself and never include your location.

### Section 6: replace the "Promotional notifications are not advertising tracking" list
- Promotional messages are sent either to all customers or to a group chosen by Yalla Cash: customers in a city or governorate, or groups based on your purchase activity in Yalla Cash (section 4). Nearby store alerts use the same list of participating stores for every user who switches them on, and the comparison with your location happens only on your device.
- We do not use an advertising ID, advertising networks or third-party analytics tools.
- We do not sell personal information or share it with third parties for advertising.
- Promotional messages in the inbox disappear 24 hours after they are delivered. Notifications about your own requests stay until you open them.
- When you open a notification, we record that it was opened (once per notification) to measure how useful our messages are.

### Section 9: add
> App usage events are kept for [N months] and then deleted. Store ratings are kept while the store remains on Yalla Cash; after an account is deleted, the rating stays in the store's average without any link to your personal information.

### Section 10: add to the list of deleted data
> …app usage events, support notes about you, and your name in the history of any message sent only to you.

## 4. Proposed policy text (Arabic, formal)

### القسم 1: إضافة إلى "المعلومات التي نجمعها"
- تقييماتك للمتاجر التي اشتريت منها (من نجمة إلى خمس نجوم).
- أحداث استخدام التطبيق عند تفعيلها: فتح التطبيق، والشاشة الرئيسية أو المتجر أو العرض الذي شاهدته، والإشعار الذي فتحته، مع الوقت وإصدار التطبيق ونوع النظام (Android أو iOS أو الويب). لا نسجّل ما تكتبه، ولا كلمات المرور أو رموز التحقق، ولا بيانات الاتصال، ولا موقعك.
- ملاحظات يكتبها فريق الدعم حول الطلبات التي ترسلها إلينا.

### القسم 4: إضافة إلى "كيف نستخدم المعلومات"
- فهم أجزاء التطبيق الأكثر استخداماً لتحسينه (أحداث الاستخدام أعلاه). تُحفظ هذه الأحداث على خوادمنا، ولا تُرسل إلى أي شركة تحليلات أو إعلانات، ولا تُستخدم لبناء ملفات إعلانية.
- عرض متوسط تقييم كل متجر. لا يرى المتجر أو العملاء الآخرون إلا المتوسط وعدد التقييمات، ولا يظهر صاحب أي تقييم.
- اختيار العروض الموجودة في يلا كاش التي تظهر لك أولاً في قسم "عروض إلك"، بناءً على المتاجر التي اشتريت منها ومدينتك ومحافظتك المختارتين.
- إرسال بعض الإشعارات الترويجية إلى مجموعة من العملاء فقط: عملاء مدينة أو محافظة، أو مجموعات تُحدَّد من نشاط الشراء في يلا كاش (لم يشترِ بعد، مشتريات قليلة، مشتريات كثيرة، تراجع في المشتريات). تُحسب هذه المجموعات من سجلات مشترياتك في يلا كاش فقط.

### القسم 5: استبدال جملة "كما لا يدمج يلا كاش حالياً شبكات إعلانية أو أدوات تحليلات"
> لا يدمج يلا كاش شبكات إعلانية أو أدوات تحليلات تابعة لجهات خارجية. أحداث الاستخدام المذكورة في القسمين 1 و4 يسجّلها يلا كاش بنفسه، ولا تتضمن موقعك أبداً.

### القسم 6: استبدال قائمة "الإشعارات الترويجية ليست تتبعاً إعلانياً"
- تُرسل الرسائل الترويجية إلى جميع العملاء أو إلى مجموعة يحددها يلا كاش: عملاء مدينة أو محافظة، أو مجموعات مبنية على نشاط الشراء في يلا كاش (القسم 4). تستخدم تنبيهات المتاجر القريبة القائمة نفسها لكل من يفعّلها، وتتم مقارنتها بموقعك على جهازك فقط.
- لا نستخدم معرّف الإعلانات ولا شبكات إعلانية ولا أدوات تحليلات تابعة لجهات خارجية.
- لا نبيع المعلومات الشخصية ولا نشاركها مع جهات خارجية لأغراض إعلانية.
- تختفي الرسائل الترويجية من صندوق الإشعارات بعد 24 ساعة من وصولها، وتبقى إشعارات طلباتك حتى تفتحها.
- عند فتح إشعار نسجّل أنه فُتح (مرة واحدة لكل إشعار) لقياس فائدة رسائلنا.

### القسم 9: إضافة
> تُحفظ أحداث استخدام التطبيق لمدة [N شهراً] ثم تُحذف. تبقى تقييمات المتاجر ما دام المتجر مشاركاً في يلا كاش، وبعد حذف الحساب يبقى التقييم ضمن متوسط المتجر دون أي ارتباط بمعلوماتك الشخصية.

### القسم 10: إضافة إلى قائمة البيانات المحذوفة
> …وأحداث استخدام التطبيق، وملاحظات الدعم الخاصة بك، واسمك في سجل أي رسالة أُرسلت إليك وحدك.

Also update "آخر تحديث" / "Last updated" in both copies (`docs/privacy-policy/index.html`, `landing-page/privacy/index.html`) when publishing.

## 5. Google Play Data Safety (Customer app): changes to declare

Only add these once the matching feature is switched on in production.

| Data type (Play category) | Collected | Shared | Purpose | Optional | Feature |
|---|---|---|---|---|---|
| App activity → App interactions | Yes | No | Analytics | No (server-side switch; no in-app opt-out yet) | `analytics` |
| App activity → Other user-generated content (store ratings) | Yes | No | App functionality | Yes | `storeRatings` |
| Purchase history (check the current declaration) | Yes | No | add **Personalization** and **Developer communications** | — | segments, `personalizedOffers` |
| Approximate location: selected city/governorate (check the current declaration) | Yes | No | add **Personalization** | — | city campaigns, `personalizedOffers` |

Unchanged:
- No data is shared with third parties for these features.
- Data is encrypted in transit (HTTPS).
- Account deletion removes usage events and support notes, and keeps ratings only as an anonymous part of the store average.

## 6. Merchant app

Team accounts add cashier and employee sign-ins for a store. Each one stores an email address, a display label, a role, and which invoices that account registered.

If the Merchant app has its own Play listing:
- Its Data Safety should declare **Personal info → Email address** for **Account management**, if not already declared.
- It should declare **App activity → Other actions** (sales attribution) for **App functionality**.

## 7. Checklist before switching anything on

1. Owner picks the usage-event retention period. The purge job is implemented and tested.
2. Policy text above is reviewed and published in both copies, with the date updated.
3. The Data Safety form is updated in Play Console.
4. Then the flags are switched on in Admin → Features (each change is audited), and segment, city and single-customer campaigns may be used.
