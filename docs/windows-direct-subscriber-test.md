# Windows: direct subscriber activation test

This separate branch starts from the Android retest revision 7579a42. It does
not include new indexes, Cloud Functions, SMS, or a change to Android native
build configuration. Keep the already working retest checkout as a fallback.

## 1. Download and prepare the new checkout

Open PowerShell and run blocks in order in the same window:

```powershell
Set-Location -LiteralPath 'G:\test\power-house' -ErrorAction Stop
$ref = 'origin/fix/power-house-direct-subscriber'
git fetch origin '+refs/heads/fix/power-house-direct-subscriber:refs/remotes/origin/fix/power-house-direct-subscriber'
if ($LASTEXITCODE -ne 0) { throw 'Fetch failed' }
git merge-base --is-ancestor 7579a42 $ref
if ($LASTEXITCODE -ne 0) { throw 'Latest retest baseline is missing' }
$old = 'G:\test\Power-House-retest'
$next = 'G:\test\Power-House-direct'
if (Test-Path -LiteralPath $next) { throw 'The new worktree already exists' }
git worktree add --detach $next $ref
if ($LASTEXITCODE -ne 0) { throw 'Worktree creation failed' }
Set-Location -LiteralPath $next -ErrorAction Stop

$cfg = Join-Path $old 'android\app\google-services.json'
$project = (Get-Content -LiteralPath $cfg -Raw -ErrorAction Stop | ConvertFrom-Json).project_info.project_id
if ($project -ne 'powershare-90bd1') { throw 'Unexpected Firebase project' }
Copy-Item -LiteralPath $cfg -Destination '.\android\app\google-services.json' -ErrorAction Stop

$gradle = Join-Path $old 'android\build.gradle.kts'
git diff --quiet 7579a42 HEAD -- android/build.gradle.kts
if ($LASTEXITCODE -ne 0) { throw 'Gradle source changed; do not copy the old override' }
if ((Test-Path -LiteralPath $gradle) -and (Select-String -LiteralPath $gradle -SimpleMatch 'G:/test/flutter-maven' -Quiet)) {
  Copy-Item -LiteralPath $gradle -Destination '.\android\build.gradle.kts' -ErrorAction Stop
}
git log -1 --oneline
```

## 2. Build the APK with the same Flutter SDK

```powershell
$flutter = 'G:\tools\flutter-3.41.9\bin\flutter.bat'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
& $flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'Pub get failed' }
& $flutter build apk --debug --target-platform android-arm64
if ($LASTEXITCODE -ne 0) { throw 'APK build failed' }
explorer.exe /select,"G:\test\Power-House-direct\build\app\outputs\flutter-apk\app-debug.apk"
```

## 3. Review and publish only the rules before testing

Back up the active Firestore Rules from Firebase Console first. This release
allows a confirmed consumer to claim an unclaimed numeric Excel record in the
selected generator without comparing a subscriber email; the app still
requires Firebase email verification. A short subscription number does not
authenticate identity and should be used with synthetic data for validation.
Publishing rules affects the whole selected project, including older clients.
No Firestore index or existing data needs to be reset.

```powershell
Set-Location -LiteralPath 'G:\test\Power-House-direct'
firebase.cmd deploy --only firestore:rules --project powershare-90bd1
if ($LASTEXITCODE -ne 0) { throw 'Rules deployment failed' }
```

## 4. Test using the existing demo rows

- If the consumer account already has a verified email and was waiting for
  activation under the correct generator, sign into that same account. Enter
  `002` exactly, including the zeros, if the row is still active and unlinked.
  No reimport or owner-side email setup is needed.
- To verify a new registration, use a different demo email and a different
  active/unlinked number (for example `003`). Enter the exact displayed
  generator name, email and a password together, confirm the email, return to
  the app and press **تحققت من البريد** if needed. For an exact unique generator
  name, the next screen asks only for the subscription number. If the name is
  ambiguous or incorrect, select the generator from the displayed list.
- Open **الملف**. Confirm the imported name, phone, subscription number and
  previous reading. Existing bills and readings for that row should be
  available as applicable. An imported previous-reading value does not create
  a new reading event.
- Restart the app and verify the same user stays linked. A second verified
  test account must not be able to reclaim the same row. Use a different
  unclaimed row for that account.

No changes are merged into `main`. Build and test before approving a merge.
