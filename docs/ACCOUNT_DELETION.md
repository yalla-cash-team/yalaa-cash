# Account deletion: manual procedure

Applies to customer accounts. Public page: `https://yalla-cash-team.github.io/yalaa-cash/account-deletion/`. Promise to customers: deletion is completed **within 30 days** of the request.

## Where requests come from

- **In the app:** the customer taps Menu → الحساب → حذف الحساب. The request appears in Admin → المستخدمون → "طلبات حذف الحساب (N)", with the request date, phone/email, points balance and pending requests.
- **By email** to the policy address. Nothing appears in Admin, so note the date the email arrived: the 30 days start then.

## Steps

1. **Verify identity (email requests only).** The email must come from the address the customer signs in with via Google, or name the phone number registered to the account. If it doesn't match, reply asking for that information. Do not delete an account you can't match.
2. **Settle pending requests.** Admin refuses the deletion while a cash request or digital product redemption is pending. Settle or reject each one in "طلبات الكاش" / "طلبات استبدال المنتجات" first.
3. **Contact the customer about their balance.** If the balance is above 0, tell the customer the exact number of points and that remaining points can no longer be used after deletion. They may use the points first. Keep a note of when you told them.
4. **Carry out the deletion in Admin.** Use "تنفيذ الحذف" on the request (or the delete icon in the customers table for an email request). The dialog shows the balance and pending requests. With a balance, tick "أبلغنا العميل أن رصيده (X نقطة) لن يكون قابلاً للاستخدام بعد الحذف". Only tick it after step 3. For a Google account, copy the customer's email first: Yalla Cash no longer has it after the deletion, and step 5 may need it.
5. **Check the result message.**
   - "تم حذف حساب … بالكامل": the customer had no purchase or redemption records, and everything was erased.
   - "تم حذف بيانات … الشخصية، وبقيت سجلاته المالية دون اسم": personal data was removed. Purchases, points, settlements and commissions remain under the name "عميل محذوف".
   - If the message says the Google account could not be removed from Firebase, open the Firebase console → Authentication → Users, find the customer's email, and delete the user.
6. **Reply to the customer** (email requests, or if they asked) confirming that the account was deleted. Do this within 30 days of the request.

## What the system does

| Deleted | Kept, without personal data |
|---|---|
| Name, phone, email, password, Google/Firebase sign-in record | Purchases, points ledger, loyalty transactions |
| Sign-in sessions, device notification tokens, inbox notifications | Cash and digital product redemptions (recipient phone cleared) |
| Assistant question logs, verification-code records | Merchant settlements and commissions |
| Governorate/city, membership level data | Deletion record: dates, admin, points balance at deletion, mode |

A deleted customer cannot sign in, and their QR code stops working. The same phone or email can register again as a new customer.

## Do not

- Delete customer rows directly in the database. Use Admin, which enforces the rules above.
- Tick the balance confirmation without telling the customer first.
- Promise a fixed retention period for financial records. The policy says they are kept "for as long as needed for merchant settlement, accounting and legal obligations".
