import {cpSync, existsSync, mkdirSync, readFileSync, writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {fileURLToPath} from 'node:url';

const folder = fileURLToPath(new URL('.', import.meta.url));
const root = join(folder, '..');
const target = join(folder, '.work', 'app');
const project = process.argv[2];
const production = readFileSync(join(root, 'lib/config/app_config.dart'), 'utf8')
  .match(/firebaseProjectId = '([^']+)'/)?.[1];
if (!production || !/^powerhouse-demo-[a-z0-9-]{3,14}$/.test(project ?? '') || project === production) {
  throw new Error('Use a dedicated test project ID such as powerhouse-demo-partner1.');
}
if (existsSync(target)) throw new Error('Move demo/.work/app aside before preparing a new copy.');
mkdirSync(target, {recursive: true});
const excluded = /(?:^|[/\\])(?:google-services\.json|GoogleService-Info\.plist|firebase_options\.dart|app_config\.dart|local\.properties|\.gradle|build)(?:$|[/\\])/;
for (const name of ['lib', 'assets', 'android', 'pubspec.yaml', 'pubspec.lock', 'firestore.rules', 'firestore.indexes.json']) {
  cpSync(join(root, name), join(target, name), {recursive: true, filter: (path) => !excluded.test(path)});
}
function update(file, from, to) {
  const path = join(target, file);
  const source = readFileSync(path, 'utf8');
  const matches = typeof from === 'string' ? source.includes(from) : from.test(source);
  if (!matches) throw new Error(`Could not apply demo override to ${file}`);
  writeFileSync(path, source.replace(from, to));
}
update('android/app/build.gradle.kts', 'applicationId = "com.example.power_share"',
  'applicationId = "com.example.power_share.demo"');
update('android/app/src/main/AndroidManifest.xml', /android:label="[^"]*"/, 'android:label="بوابة المولدات — عرض"');
update('lib/services/firebase_service.dart', "import '../config/app_config.dart';",
  "import '../firebase_options.dart';");
update('lib/services/firebase_service.dart', /  static Future<void> initialize\(\) async \{[\s\S]*?\n  \}/,
  `  static Future<void> initialize() async {
    final options = DefaultFirebaseOptions.currentPlatform;
    if (options.projectId != '${project}') {
      throw StateError('إعدادات Firebase لا تطابق مشروع العرض.');
    }
    await Firebase.initializeApp(options: options);
  }`);
update('lib/services/firebase_service.dart', /^import 'package:flutter\/foundation.dart';\n/m, '');
update('lib/features/metering/screens.dart', /  Future<void> pickImage\(ImageSource source\) async \{[\s\S]*?\n  \}/,
  `  Future<void> pickImage(ImageSource source) async {
    setState(() => message =
        'رفع الصور غير متاح في نسخة العرض على Spark. يمكنك حفظ القراءة بدون صورة.');
  }`);
update('lib/features/metering/screens.dart', /^Uint8List _compressMeterPhoto[\s\S]*$/m, '');
update('lib/features/metering/screens.dart', /^import 'package:image\/image.dart' as image;\n/m, '');
update('lib/features/metering/screens.dart', /^import 'package:flutter\/foundation.dart';\n/m, '');
update('lib/features/metering/screens.dart', '  Uint8List? jpeg;\n  bool selecting = false;', '');
update('lib/features/metering/screens.dart', /\bsaving \|\| selecting\b/g, 'saving');
update('lib/features/metering/screens.dart', ', jpeg: jpeg', '');
update('lib/features/metering/screens.dart', '              if (jpeg != null) Image.memory(jpeg!, height: 140),\n', '');
update('lib/features/metering/repository.dart', /^import '(?:dart:typed_data|package:firebase_storage\/firebase_storage.dart)';\n/gm, '');
update('lib/features/metering/repository.dart', ', Uint8List? jpeg', '');
update('lib/features/metering/repository.dart', /    String\? photoUrl;[\s\S]*?(?=    await store.db.runTransaction)/, '');
update('lib/features/metering/repository.dart', "        if (photoUrl != null) 'photoUrl': photoUrl,\n", '');
update('lib/features/subscriptions/screen.dart', /^import 'package:cloud_functions\/cloud_functions.dart';\n/m, '');
update('lib/features/subscriptions/screen.dart', /final subscriptionFunctionsProvider[\s\S]*?;\n/, '');
update('lib/features/subscriptions/screen.dart', /  Future<void> claim\(\) async \{[\s\S]*?\n  \}/,
  `  Future<void> claim() async {
    setState(() => error =
        'ربط الاشتراك غير متاح في نسخة العرض على Spark. سجّل الدخول بحساب مشترك تجريبي مربوط مسبقًا.');
  }`);
update('lib/features/subscriptions/screen.dart', '          const SizedBox(height: PortalTokens.lg),\n          OutlinedButton.icon(',
  `          const SizedBox(height: PortalTokens.lg),
          const Text('ربط الاشتراك غير متاح في نسخة العرض على Spark. استخدم حسابًا تجريبيًا مربوطًا مسبقًا.'),
          OutlinedButton.icon(`);
update('lib/features/subscriptions/screen.dart', /Future<void> confirmSubscriptionUnlink\([\s\S]*$/,
  `Future<void> confirmSubscriptionUnlink(
    BuildContext context, WidgetRef ref, String subscriberId) async {
  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
    content: Text('فك ربط الاشتراك غير متاح في نسخة العرض على Spark.'),
  ));
}
`);
update('pubspec.yaml', /^  (?:cloud_functions|firebase_storage):[^\n]+\n/gm, '');
writeFileSync(join(target, 'spark.firebase.json'), JSON.stringify({
  firestore: {rules: 'firestore.rules', indexes: 'firestore.indexes.json'},
}, null, 2));
console.log(target);
