import 'package:shared_preferences/shared_preferences.dart';
import 'contact_fields.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/tenant_provider.dart';

bool realEmail(String value) =>
    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value.trim()) &&
    !value.trim().toLowerCase().endsWith('@powershare.app') &&
    !value.trim().toLowerCase().endsWith('@id.generatorportal.app');
bool validNationalId(String value) =>
    RegExp(r'^\d{9,10}$').hasMatch(normalizeDigits(value).trim());
String? passwordError(
  String password,
  String confirm,
  String id,
  String phone,
) {
  if (password.length < 8 ||
      !RegExp(r'\p{L}', unicode: true).hasMatch(password) ||
      !RegExp(r'\d').hasMatch(password)) {
    return 'استخدم 8 أحرف على الأقل، تشمل حرفاً ورقماً';
  }
  if (password == id ||
      password == phone ||
      password == phone.replaceAll(RegExp(r'\D'), '')) {
    return 'لا تستخدم الهوية أو الهاتف كلمة مرور';
  }
  return password == confirm ? null : 'كلمتا المرور غير متطابقتين';
}

const passwordRules =
    '8 أحرف على الأقل • حرف ورقم • تختلف عن الهوية والهاتف • التأكيد مطابق';
const genericAuthError =
    'تعذّر إكمال الطلب. تحقق من البيانات أو الاتصال وحاول مجدداً.';
String credentialError(Object error) {
  if (error is CredentialFailure) return error.message;
  if (error is FirebaseAuthException) {
    return switch (error.code) {
      'too-many-requests' => 'محاولات كثيرة. انتظر قليلاً ثم حاول مجدداً.',
      'network-request-failed' =>
        'تعذّر الاتصال. تحقق من الإنترنت وحاول مجدداً.',
      'requires-recent-login' =>
        'أعد التحقق بكلمة المرور الحالية ثم كرر التغيير.',
      _ => genericAuthError,
    };
  }
  return genericAuthError;
}

class CredentialFailure implements Exception {
  final String message;
  const CredentialFailure(this.message);
}

class AttemptThrottle {
  final DateTime Function() now;
  int failures = 0;
  DateTime? blockedUntil, lastEmail;
  String? emailFailure;
  AttemptThrottle({DateTime Function()? clock}) : now = clock ?? DateTime.now;
  void check() {
    if (blockedUntil != null && now().isBefore(blockedUntil!)) {
      throw const CredentialFailure(
        'محاولات كثيرة. انتظر دقيقة ثم حاول مجدداً.',
      );
    }
  }

  void message() {
    check();
    if (lastEmail != null &&
        now().difference(lastEmail!) < const Duration(seconds: 60)) {
      throw const CredentialFailure('انتظر دقيقة قبل طلب رسالة جديدة.');
    }
    lastEmail = now();
  }

  void failed() {
    if (++failures >= 5) {
      blockedUntil = now().add(const Duration(minutes: 1));
      failures = 0;
    }
  }

  void succeeded() {
    failures = 0;
    blockedUntil = null;
  }
}

final sharedCredentialThrottle = AttemptThrottle();

abstract class CredentialService {
  String get email;
  String? get verificationSendError => null;
  int get emailCooldownSeconds => 0;
  bool get verified => false;
  Future<void> loginEmail(String email, String password);
  Future<void> registerEmail(String email, String password, String confirm);
  Future<void> registerConsumerEmail(
      String email, String password, String generatorId) {
    return registerEmail(email, password, password);
  }

  Future<void> registerReaderEmail(String email, String password, String code) {
    if (!validMeterInviteCode(code)) {
      throw const CredentialFailure('أدخل رمز دعوة صالحاً من صاحب المولد');
    }
    return registerEmail(email, password, password);
  }

  Future<void> sendVerification();
  Future<void> refresh();
  Future<void> sendReset(String email);
  Future<void> reauthenticatePassword(String password);
  Future<void> finishAccount({String id = '', String phone = ''});
  Future<void> changePassword(
    String password,
    String confirm,
    String id, {
    String phone = '',
  });
}

String pendingConsumerGeneratorKey(String uid) => 'consumer-generator-v1/$uid';

String pendingConsumerGeneratorIdKey(String uid) =>
    'consumer-generator-id-v1/$uid';

String pendingReaderInviteKey(String uid) => 'reader-enrollment-v1/$uid';

bool validMeterInviteCode(String code) =>
    RegExp(r'^[a-f0-9]{32}$').hasMatch(code);

class FirebaseCredentialService extends CredentialService {
  final FirebaseAuth auth;
  final FirebaseFirestore db;
  final AttemptThrottle throttle;
  FirebaseCredentialService(this.auth, this.db, {AttemptThrottle? throttle})
      : throttle = throttle ?? sharedCredentialThrottle;
  @override
  int get emailCooldownSeconds {
    final sent = throttle.lastEmail;
    if (sent == null) return 0;
    return ((60000 - throttle.now().difference(sent).inMilliseconds) / 1000)
        .ceil()
        .clamp(0, 60);
  }

  @override
  String? get verificationSendError => throttle.emailFailure;
  User get user =>
      auth.currentUser ?? (throw const CredentialFailure(genericAuthError));
  @override
  String get email => auth.currentUser?.email ?? '';
  @override
  bool get verified =>
      auth.currentUser?.emailVerified == true && realEmail(email);
  void checkEmail(String value) {
    if (!realEmail(value)) {
      throw const CredentialFailure(
        'أدخل بريداً إلكترونياً حقيقياً يمكنك فتحه',
      );
    }
  }

  @override
  Future<void> loginEmail(String value, String password) async {
    checkEmail(value);
    throttle.check();
    try {
      await auth.signInWithEmailAndPassword(
        email: value.trim(),
        password: password,
      );
      throttle.succeeded();
    } catch (_) {
      throttle.failed();
      rethrow;
    }
  }

  @override
  Future<void> registerEmail(String value, String password, String confirm) =>
      _register(value, password, confirm);

  @override
  Future<void> registerReaderEmail(String email, String password, String code) {
    if (!validMeterInviteCode(code)) {
      throw const CredentialFailure('أدخل رمز دعوة صالحاً من صاحب المولد');
    }
    return _register(email, password, password, readerInvite: code);
  }

  @override
  Future<void> registerConsumerEmail(
      String email, String password, String generatorId) {
    final id = generatorId.trim();
    if (id.isEmpty || id.contains('/')) {
      throw const CredentialFailure('اختر مولّداً من القائمة');
    }
    return _register(email, password, password, generatorId: id);
  }

  Future<void> _register(
    String value,
    String password,
    String confirm, {
    String? readerInvite,
    String? generatorId,
  }) async {
    checkEmail(value);
    final issue = passwordError(password, confirm, '', '');
    if (issue != null) throw CredentialFailure(issue);
    throttle.check();
    try {
      final preferences = readerInvite == null && generatorId == null
          ? null
          : await SharedPreferences.getInstance();
      final result = await auth.createUserWithEmailAndPassword(
        email: value.trim(),
        password: password,
      );
      if (readerInvite != null &&
          !await preferences!.setString(
            pendingReaderInviteKey(result.user!.uid),
            readerInvite,
          )) {
        throw const CredentialFailure(
          'تعذّر حفظ الدعوة على الجهاز. حاول مجدداً.',
        );
      }
      if (generatorId != null &&
          !await preferences!.setString(
            pendingConsumerGeneratorIdKey(result.user!.uid),
            generatorId,
          )) {
        throw const CredentialFailure('تعذّر حفظ اختيار المولد على الجهاز.');
      }
      throttle.succeeded();
      await sendVerification();
    } catch (_) {
      throttle.failed();
      rethrow;
    }
  }

  @override
  Future<void> sendVerification() async {
    throttle.message();
    try {
      await user.sendEmailVerification();
      throttle.emailFailure = null;
    } catch (e) {
      throttle.emailFailure = credentialError(e);
      rethrow;
    }
  }

  @override
  Future<void> refresh() async {
    await user.reload();
    await user.getIdToken(true);
  }

  @override
  Future<void> sendReset(String value) async {
    checkEmail(value);
    throttle.message();
    try {
      await auth.sendPasswordResetEmail(email: value.trim());
    } on FirebaseAuthException catch (error) {
      // Do not reveal whether an email account exists.
      if (!['user-not-found', 'invalid-email'].contains(error.code)) rethrow;
    }
  }

  Future<void> requireRecent() async {
    final uid = user.uid;
    final token = await user.getIdTokenResult(true);
    if (auth.currentUser?.uid != uid ||
        token.authTime == null ||
        DateTime.now().difference(token.authTime!) >
            const Duration(minutes: 5)) {
      throw const CredentialFailure(
        'أعد التحقق بكلمة المرور الحالية ثم كرر التغيير.',
      );
    }
  }

  @override
  Future<void> reauthenticatePassword(String password) async {
    throttle.check();
    try {
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password),
      );
      await user.getIdToken(true);
      throttle.succeeded();
    } catch (_) {
      throttle.failed();
      rethrow;
    }
  }

  @override
  Future<void> finishAccount({String id = '', String phone = ''}) async {
    final issue = contactError(phone, id);
    if (!verified || issue != null) {
      throw CredentialFailure(issue ?? 'تحقق من البريد أولاً');
    }
    await db.collection('users').doc(user.uid).update({
      'phone': normalizeMobile(phone),
      'idNumber': normalizeDigits(id).trim(),
    });
  }

  @override
  Future<void> changePassword(
    String password,
    String confirm,
    String id, {
    String phone = '',
  }) async {
    final issue = passwordError(password, confirm, id, phone);
    if (issue != null) throw CredentialFailure(issue);
    await requireRecent();
    await user.updatePassword(password);
  }
}

final credentialServiceProvider = Provider<CredentialService>(
  (ref) => FirebaseCredentialService(
    FirebaseAuth.instance,
    ref.watch(firestoreProvider),
  ),
);
final credentialFlowProvider = StateProvider<bool>((ref) => false);
final loginNoticeProvider = StateProvider<String?>((ref) => null);
