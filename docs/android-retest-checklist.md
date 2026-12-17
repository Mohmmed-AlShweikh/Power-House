# Android retest checklist

Build using the SDK and local Maven workaround in [Windows instructions](windows-combined-test.md).
No APK, main merge, Firebase deployment, SMS, or Functions are performed by this branch.

## Build on Windows without changing the previous checkout

Run the following in the same PowerShell window. Keep the old worktree as a
fallback; if the new path already exists, stop and inspect it rather than
overwriting any files.

```powershell
Set-Location -LiteralPath 'G:\test\power-house' -ErrorAction Stop
$ref = 'origin/fix/power-house-apk-feedback'
git fetch origin '+refs/heads/fix/power-house-apk-feedback:refs/remotes/origin/fix/power-house-apk-feedback'
if ($LASTEXITCODE -ne 0) { throw 'Fetch failed' }
git merge-base --is-ancestor 66a8cf0 $ref
if ($LASTEXITCODE -ne 0) { throw 'The new branch must include 66a8cf0' }
git log -1 --oneline $ref
$old = 'G:\test\Power-House-combined'
$next = 'G:\test\Power-House-retest'
if (Test-Path -LiteralPath $next) { throw 'The retest folder already exists' }
git worktree add --detach $next $ref
if ($LASTEXITCODE -ne 0) { throw 'Worktree creation failed' }
Set-Location -LiteralPath $next -ErrorAction Stop

$cfg = Join-Path $old 'android\app\google-services.json'
$project = (Get-Content -LiteralPath $cfg -Raw -ErrorAction Stop | ConvertFrom-Json).project_info.project_id
if ($project -ne 'powershare-90bd1') { throw 'Unexpected Firebase project' }
Copy-Item -LiteralPath $cfg -Destination '.\android\app\google-services.json' -ErrorAction Stop

$gradle = Join-Path $old 'android\build.gradle.kts'
git diff --quiet 66a8cf0 HEAD -- android/build.gradle.kts
if ($LASTEXITCODE -ne 0) { throw 'The Gradle source changed. Do not copy a local override wholesale.' }
if ((Test-Path -LiteralPath $gradle) -and (Select-String -LiteralPath $gradle -SimpleMatch 'G:/test/flutter-maven' -Quiet)) {
  Copy-Item -LiteralPath $gradle -Destination '.\android\build.gradle.kts' -ErrorAction Stop
}
$flutter = 'G:\tools\flutter-3.41.9\bin\flutter.bat'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
& $flutter pub get
if ($LASTEXITCODE -ne 0) { throw 'Pub get failed' }
& $flutter build apk --debug --target-platform android-arm64
if ($LASTEXITCODE -ne 0) { throw 'APK build failed' }
explorer .\build\app\outputs\flutter-apk
```

## Firestore rollout

Backup the currently deployed rules. Verify the Firebase project and publish the
revised rules deliberately after review: they apply to existing clients too.
The baseline composite indexes must already be enabled. If
`firestore.indexes.json` is unchanged from the already deployed baseline, there
is no new index to deploy for this update. For a reviewed rollout, use:

```powershell
firebase.cmd deploy --only firestore:rules --project powershare-90bd1
```

Wait for `Deploy complete!`, then test using demo accounts in that project.

## Use the established demo roles and fixture records

- Owner: ensure assigning multiple currently unassigned subscribers shows
  progress and success, and choosing a worker first never lists subscribers
  already assigned to a worker. Revoke, restore, and refresh the worker views.
- Worker, between rounds: show the assigned subscribers read-only, allow lookup,
  and disable recording a new reading. Save a change in the profile.
- Owner: confirm 8:00 AM and midnight each save independently and reappear after
  reopening the sheet. Check the price and invite-days cursor on Android.
- Consumer: verify a published meter cycle shows in the readings tab and old
  monthly invoices/approved payments remain unchanged.
- Owner and consumer: authorize the pre-imported number `002` for an actual
  verified test email, then enter just `002`. Before claiming, try a different
  verified demo email and confirm it does not bind or disclose the record.
- At the device's normal and large font sizes, check the worker/invite and
  round statement cards and their actions for legible spacing.
