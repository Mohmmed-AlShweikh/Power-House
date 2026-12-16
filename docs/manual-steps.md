# Manual Firebase steps (Windows PowerShell)

For the current APK-feedback branch, see [the Android verification checklist](apk-feedback-verification.md).

1. Use a clean TEST project on Spark. Do not enable billing, Storage, Functions or SMS. Free quotas are finite.
2. In Authentication → Sign-in method enable Email/Password; disable Phone and unused providers. Configure verification/reset email templates. Follow `docs/spark-phase1.md` for existing Phase-1 setup and manual super-admin bootstrap (same UID, no account migration).
3. Keep your local `android/app/google-services.json` and `android/gradle.properties` private and uncommitted.
4. Install Node.js and Firebase CLI on Windows: `npm install -g firebase-tools`. Sign in with `firebase login`.
5. To test rules locally, install Java 21, then run `npm ci --prefix tools/rules-tests` and `firebase emulators:exec --project demo-generator-portal --config firebase.auth-test.json --only auth,firestore "node --test tools/rules-tests/auth.test.mjs tools/rules-tests/rules.test.mjs"`. The demo project is local only.
6. After reviewing/testing this branch, deploy rules/indexes yourself to your TEST project: `firebase deploy --only firestore:rules,firestore:indexes --project YOUR_TEST_PROJECT_ID`. No deployment is run by this work.
7. Run `flutter pub get` and `flutter run -d YOUR_ANDROID_DEVICE_ID`. Real mail delivery and Android hardware must be tested on your device.
8. Stage 3 adds `billingSettings/{generatorId}` and invoice snapshots. Deploy the matching rules from this branch; no new composite index is needed. In the owner app choose المزيد → إعدادات الفوترة, set the actual unit name, price, minimum consumption, cycle days and rounding threshold, then save before issuing new bills. Old invoices are never rewritten. Partial payments and reading rounds are not part of this stage.
9. Owner → المزيد → عمال قراءة العدادات → إنشاء رمز دعوة. Share the one-use code privately. Worker registers from the dedicated «عامل قراءة» tab (code, email and password), then verifies email. The same screen supports revoke and restore. Between rounds the worker can look up their assigned subscribers and previous reading without recording.
10. Owner → المزيد → جولات القراءة والفوترة. Add a subscriber or import Excel, then manage subscribers, meter QR, and assignments from «المشتركون» or the worker screen. Automatic phone linking is not enabled; never use a phone match as ownership proof. To test historical billing, use an existing demo billing link. Consumers see published invoices and payments under «الفواتير», and meter readings under «القراءات».
11. Stage 7: deploy this branch's indexes/rules, then owner → المزيد → المالية → إعادة حساب الملخصات once to include existing test records. This is an owner action in your test project, not executed here. If the device dies during repair, wait 10 minutes and retry. Add/edit/soft-delete costs by category/date, inspect monthly/round/custom totals, and reverse erroneous cycle payments with a reason from the statement. Spark quotas are finite; repair scans history and should be rare.
12. Owner → المزيد → إرسال الفواتير. Choose a round, issue invoices and monitor progress. Retry skips completed rows. Only linked accounts receive an in-app invoice alert. No WhatsApp or SMS is sent. The unlinked summary does not block issuing their invoices.

13. Final Windows test checkout/deployment (replace project/device placeholders yourself):

```powershell
git fetch origin
git switch feature/free-tier-billing
git pull --ff-only
flutter pub get
npm ci --prefix tools/rules-tests
firebase emulators:exec --project demo-generator-portal --config firebase.auth-test.json --only auth,firestore "node --test tools/rules-tests/auth.test.mjs tools/rules-tests/rules.test.mjs"
firebase deploy --only firestore:rules,firestore:indexes --project YOUR_TEST_PROJECT_ID
flutter build apk --debug
flutter run -d YOUR_ANDROID_DEVICE_ID
```

14. Super-admin bootstrap: create/verify your real email through the app, copy its Authentication UID, then create `users/{UID}` manually with `role: super_admin`, `status: approved`, `subscriptionStatus: active`, matching `email`, `name`, `phone: ""`, `idNumber: ""`, `credentialVersion: 2`, `ampereLimit: 0`, numeric epoch-millisecond `createdAt`; omit `generatorId`. Sign in again. All regular owner/consumer approvals thereafter use app screens, not console editing.
15. On-device checklist: follow the current [Android verification checklist](apk-feedback-verification.md) on staging. Test both light and dark, keyboard behavior, verification/reset email links and Android PDF export.
