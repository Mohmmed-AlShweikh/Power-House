# Power-House: manual verification after the APK feedback

This branch changes the Flutter client, Firestore rules and indexes. Building an
APK does not deploy the rules. Use a demo or staging Firebase project already
configured for this app before exercising new Firestore access. Do not point
the new client at production or deploy production rules just to test the APK.

1. From the generator owner account, import each file in
   `test/fixtures/subscriber_workbooks` into a clean demo generator. Preview ten
   entries; confirm subscription identifiers `001` through `010`, and confirm that
   a saved import is immediately visible under «المشتركون». Retrying the same
   import must not create duplicates.
2. Assign different subsets to two active workers. Reassign an unread subscriber
   during an open round and verify the new worker can record it. A finished
   reading should stay attributed to its original reader. To populate the
   between-round list for pre-existing records, use «تحديث قوائم العرض للعمال»
   once on the owner's worker screen.
3. Register a worker using the dedicated invite, email and password form. Verify
   email, open a round, scan the worker's original meter QR, then close the round.
   Verify the read-only list, disabled recording and scoped history. Revoke and
   restore the worker with the owner account.
4. Issue invoices, leave and reopen the screen during processing, then resume.
   Confirm exactly one invoice per subscriber and an in-app notification only
   for linked accounts. Verify the unlinked count. Record a partial payment,
   review the month and round balances and open the subscriber invoice/reading
   tabs using a test account with an existing billing link.
5. On an Android device, export a multi-page meter-label PDF from the owner
   screen, try saving it and scan an exported label with the reader screen.
   Verify 08:00, 12:00 noon and midnight are distinct choices, and edit subscriber
   numbers and readings in the middle of the value in RTL.
6. Under the owner account, a phone number can be corrected on an unlinked
   billing record only. Automatic association using an unverified phone number
   is intentionally not implemented: a number by itself does not prove ownership
   and must not unlock another subscriber's readings, bills, or payments. This
   branch does not configure SMS, add cloud functions or change production data.

Compatible SDK used for local checks: Flutter 3.41.9. From the repository root
in PowerShell, use the existing Flutter executable for that SDK:

```powershell
& 'G:\tools\flutter-3.41.9\bin\flutter.bat' pub get
& 'G:\tools\flutter-3.41.9\bin\flutter.bat' build apk --debug --target-platform android-arm64
```
