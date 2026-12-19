# Windows: generator selection test

This branch starts from d225b1f and replaces the consumer registration text field with the generator picker. Keep the verified direct-activation worktree as a fallback. No data migration, new indexes, or Android build configuration changes are needed.

## 1. Download and prepare the new checkout

Open PowerShell and run blocks in order in the same window:

```powershell
Set-Location -LiteralPath 'G:\test\power-house' -ErrorAction Stop
$ref = 'origin/fix/power-house-generator-picker'
git fetch origin '+refs/heads/fix/power-house-generator-picker:refs/remotes/origin/fix/power-house-generator-picker'
if ($LASTEXITCODE -ne 0) { throw 'Fetch failed' }
git merge-base --is-ancestor d225b1f $ref
if ($LASTEXITCODE -ne 0) { throw 'Latest retest baseline is missing' }
$old = 'G:\test\Power-House-direct'
$next = 'G:\test\Power-House-picker'
if (Test-Path -LiteralPath $next) { throw 'The new worktree already exists' }
git worktree add --detach $next $ref
if ($LASTEXITCODE -ne 0) { throw 'Worktree creation failed' }
Set-Location -LiteralPath $next -ErrorAction Stop

$cfg = Join-Path $old 'android\app\google-services.json'
$project = (Get-Content -LiteralPath $cfg -Raw -ErrorAction Stop | ConvertFrom-Json).project_info.project_id
if ($project -ne 'powershare-90bd1') { throw 'Unexpected Firebase project' }
Copy-Item -LiteralPath $cfg -Destination '.\android\app\google-services.json' -ErrorAction Stop

$gradle = Join-Path $old 'android\build.gradle.kts'
git diff --quiet d225b1f HEAD -- android/build.gradle.kts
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
explorer.exe /select,"G:\test\Power-House-picker\build\app\outputs\flutter-apk\app-debug.apk"
```

## 3. Review and publish only the rules before testing

Back up the active Firestore Rules from Firebase Console first. The rules
allow before-sign-in reads only for a filtered query for approved, active
entries from the directory (name, sector and availability); they do not
expose private generator or subscriber documents. The existing directory
index is already deployed; publish rules only.

```powershell
Set-Location -LiteralPath 'G:\test\Power-House-picker'
firebase.cmd deploy --only firestore:rules --project powershare-90bd1
if ($LASTEXITCODE -ne 0) { throw 'Rules deployment failed' }
```

## 4. Test on the phone

- Open **إنشاء حساب → مشترك**. Tap **اختر المولّد** and choose a listed generator.
  The screen still has the same email and password fields; no typing a generator
  name. Inactive or unapproved generators should not appear.
- Verify a new demo email, reopen the app and enter an active unlinked demo
  subscription number such as `003`. Check the correct imported profile.
- Sign in to the previously activated account for `002` and confirm the link and
  data are still there. Do not re-import or try to claim `002` using another account.
- Generator owner and meter-reader registration should remain unchanged.
