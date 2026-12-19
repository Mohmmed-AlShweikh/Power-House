# Power-House: build the combined test branch in Windows

The Codex APK preview was based on `9f22322` (daily generator schedule). This
branch includes that commit, all APK-feedback improvements, private subscription
activation, and compact QR labels. The original project and its existing Android
build worktree remain untouched by these commands.

## 1. Get the exact branch in a new worktree

In PowerShell:

```powershell
Set-Location -LiteralPath 'G:\test\power-house'
git remote -v
git fetch origin main '+refs/heads/fix/power-house-apk-feedback:refs/remotes/origin/fix/power-house-apk-feedback'
if ($LASTEXITCODE -ne 0) { throw 'Fetch failed. Stop here.' }

$ref = 'origin/fix/power-house-apk-feedback'
git merge-base --is-ancestor 9f223220fd5263b3821b214958ed42d83afd4480 $ref
if ($LASTEXITCODE -ne 0) { throw 'The Codex APK commit was not found in this branch. Stop here.' }
git log -1 --oneline $ref

$preview = 'G:\test\Power-House-combined'
if (Test-Path -LiteralPath $preview) { throw 'The test folder already exists. Use a fresh folder or inspect the existing worktree.' }
git worktree add --detach $preview $ref
if ($LASTEXITCODE -ne 0) { throw 'Worktree creation failed. Stop here.' }
Set-Location -LiteralPath $preview
```

The separate worktree leaves any local edits in `G:\test\power-house` and
any local Gradle workaround in `G:\test\Power-House-build` intact. It
does not merge anything into `main`.

## 2. Set up the matching Firebase test project

The release needs **both Firestore rules and indexes**: the new access rules
control activation and historical records, and there is a new composite index
for published round invoices by generator/subscriber. A local APK build does not
deploy either one.

Use a test Firebase project with Email/Password and Firestore enabled and an
Android app matching the app package. Choose its existing or newly downloaded
`google-services.json` privately. The helper stops if its project ID is not the
one you entered. Do not deploy to a project containing live subscriber data as a
test, do not enable billing, and decline any prompt to delete unrelated indexes.

```powershell
$testProject = 'YOUR_FIREBASE_TEST_PROJECT_ID'
$config = 'G:\test\power-house\android\app\google-services.json'
if ($testProject -eq 'YOUR_FIREBASE_TEST_PROJECT_ID') { throw 'Set the ID of your Firebase test project first.' }
if (-not (Test-Path -LiteralPath $config)) { throw 'Set $config to the google-services.json downloaded for the test project.' }
if ((Get-Content -LiteralPath $config -Raw | ConvertFrom-Json).project_info.project_id -ne $testProject) {
  throw 'The Android configuration belongs to a different Firebase project.'
}
Copy-Item -LiteralPath $config -Destination '.\android\app\google-services.json'
firebase deploy --only firestore:rules,firestore:indexes --project $testProject
if ($LASTEXITCODE -ne 0) { throw 'Firestore deployment failed. Stop here.' }
```

Wait for the new index to become **Enabled** in Firebase Console → Firestore →
Indexes. If Firebase CLI says your login is expired, run `firebase login` and
retry with the same explicit test project ID. See the official
[Firestore index documentation](https://firebase.google.com/docs/firestore/query-data/indexing).

## 3. Build the APK yourself using the same Flutter SDK

```powershell
$flutter = 'G:\tools\flutter-3.41.9\bin\flutter.bat'
if (-not (Test-Path -LiteralPath $flutter)) { throw 'Find your Flutter 3.41.9 executable before building.' }
& $flutter --version
& $flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'Flutter pub get failed. Stop here.' }
& $flutter build apk --debug --target-platform android-arm64
if ($LASTEXITCODE -ne 0) { throw 'APK build failed. Keep the error output.' }
explorer .\build\app\outputs\flutter-apk
```

Use `app-debug.apk` from that worktree's build directory. If the prior ARM64
download stalls again, the earlier build used the cached Maven library in
`G:\test\flutter-maven`. Reapply the same local-only Gradle stanza in the new
worktree rather than changing the source checkout or downloading the same JAR
again. Only do that if the cached JAR matches the verified hash below.

```powershell
$engine = '1.0.0-42d3d75a56efe1a2e9902f52dc8006099c45d937'
$jar = "G:\test\flutter-maven\io\flutter\arm64_v8a_debug\$engine\arm64_v8a_debug-$engine.jar"
$hash = '45b7c1c4335f9f3f1b6a8c1d53beb728bf6970652e7f5638545463a25ca3929a'
if (-not (Test-Path -LiteralPath $jar)) { throw 'The cached JAR was not found.' }
if ((Get-FileHash -LiteralPath $jar -Algorithm SHA256).Hash -ne $hash) {
  throw 'Cached JAR checksum mismatch. Do not reuse it.'
}
if (-not (Select-String -Path '.\android\build.gradle.kts' -SimpleMatch 'G:/test/flutter-maven' -Quiet)) {
@'

allprojects {
    repositories {
        exclusiveContent {
            forRepository {
                maven { url = uri("G:/test/flutter-maven") }
            }
            filter { includeModule("io.flutter", "arm64_v8a_debug") }
        }
    }
}
'@ | Add-Content -LiteralPath '.\android\build.gradle.kts' -Encoding UTF8
}
& $flutter build apk --debug --target-platform android-arm64
if ($LASTEXITCODE -ne 0) { throw 'APK build failed. Keep the error output.' }
explorer .\build\app\outputs\flutter-apk
```

See [the manual APK checklist](apk-feedback-verification.md) and
[the private activation requirements](private-subscription-activation.md).
No APK was built in this change, and production Firebase and `main` were not
modified.
