import 'package:shared_preferences/shared_preferences.dart';
import '../models/generator_model.dart';
import '../features/metering/repository.dart';
import '../services/contact_fields.dart';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/user_model.dart';
import '../services/tenant_store.dart';
import '../services/cached_profile.dart';
import '../services/credential_service.dart';
import '../services/firestore_reads.dart';

class AuthState {
  final User? user;
  final UserProfile? profile;
  final bool loading;
  // Remains false until the first auth event and profile check finish.
  final bool startupResolved;
  final bool needsRegistration;
  final bool needsEmailVerification;
  final String? error;
  final bool pendingReaderEnrollment;

  const AuthState({
    this.user,
    this.profile,
    this.loading = true,
    this.startupResolved = false,
    this.needsRegistration = false,
    this.needsEmailVerification = false,
    this.error,
    this.pendingReaderEnrollment = false,
  });

  AuthState copyWith({
    Object? user = const _Sentinel(),
    Object? profile = const _Sentinel(),
    bool? loading,
    bool? startupResolved,
    bool? needsRegistration,
    bool? needsEmailVerification,
    bool? pendingReaderEnrollment,
    Object? error = const _Sentinel(),
  }) =>
      AuthState(
        user: user is _Sentinel ? this.user : user as User?,
        profile: profile is _Sentinel ? this.profile : profile as UserProfile?,
        loading: loading ?? this.loading,
        startupResolved: startupResolved ?? this.startupResolved,
        needsRegistration: needsRegistration ?? this.needsRegistration,
        needsEmailVerification:
            needsEmailVerification ?? this.needsEmailVerification,
        pendingReaderEnrollment:
            pendingReaderEnrollment ?? this.pendingReaderEnrollment,
        error: error is _Sentinel ? this.error : error as String?,
      );
}

class _Sentinel {
  const _Sentinel();
}

// ── Notifier ───────────────────────────────────────────────────────────────────

class AuthNotifier extends StateNotifier<AuthState> {
  AuthNotifier({FirebaseAuth? auth, FirebaseFirestore? firestore})
      : _auth = auth ?? FirebaseAuth.instance,
        _db = firestore ?? FirebaseFirestore.instance,
        super(const AuthState()) {
    _init();
  }

  final FirebaseAuth _auth;
  final FirebaseFirestore _db;
  Timer? _startupTimer;
  StreamSubscription? _authSub;
  StreamSubscription? _profileSub;

  late final credentials = FirebaseCredentialService(_auth, _db);

  void _init() async {
    // Timeout safety net
    _startupTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && state.loading) state = state.copyWith(loading: false);
    });

    // Privileged accounts are provisioned only by a trusted administrator.
    _authSub = _auth.authStateChanges().listen((u) async {
      if (u == null) {
        _profileSub?.cancel();
        _profileSub = null;
        state = state.copyWith(
            user: null,
            profile: null,
            loading: false,
            startupResolved: true,
            needsRegistration: false,
            pendingReaderEnrollment: false,
            needsEmailVerification: false,
            error: const _Sentinel());
        return;
      }
      state = state.copyWith(
          user: u,
          profile: null,
          loading: true,
          startupResolved: false,
          pendingReaderEnrollment: false,
          needsRegistration: false);
      await _loadAndCheckProfile(u.uid);
      if (mounted && _auth.currentUser?.uid == u.uid) {
        state = state.copyWith(startupResolved: true);
      }
    }, onError: (_) {
      state = state.copyWith(loading: false, startupResolved: true);
    });
  }

  Future<void> _loadAndCheckProfile(String uid) async {
    await _profileSub?.cancel();
    if (!credentials.verified) {
      if (mounted) {
        state = state.copyWith(
            user: _auth.currentUser,
            profile: null,
            needsEmailVerification: true,
            needsRegistration: false,
            loading: false,
            startupResolved: true);
      }
      return;
    }
    var pendingReaderEnrollment = false;
    void apply(DocumentSnapshot<Map<String, dynamic>> doc) {
      if (!mounted || _auth.currentUser?.uid != uid) return;
      if (!doc.exists) {
        state = state.copyWith(
            user: _auth.currentUser,
            profile: null,
            needsEmailVerification: !credentials.verified,
            needsRegistration: true,
            pendingReaderEnrollment: pendingReaderEnrollment,
            loading: false);
        return;
      }
      state = state.copyWith(
          user: _auth.currentUser,
          profile: UserProfile.fromMap(uid, doc.data()!),
          needsEmailVerification: !credentials.verified,
          needsRegistration: false,
          pendingReaderEnrollment: false,
          loading: false,
          error: null);
    }

    try {
      // SDK cache is scoped to this Firebase UID, not a role in preferences.
      // Server snapshots keep validating approval/membership after fast routing.
      final cached = await readCachedProfile(_db, uid);
      if (cached != null && cached.exists) {
        apply(cached);
        if (mounted && _auth.currentUser?.uid == uid) {
          state = state.copyWith(startupResolved: true);
        }
      } else {
        final userRef = _db.collection('users').doc(uid);
        var doc = await retryFirestore(
          () => Stream.fromFuture(
            userRef.get(const GetOptions(source: Source.server)),
          ),
        ).first;
        if (!doc.exists && _auth.currentUser?.uid == uid) {
          final code = await _readPendingReaderInvite(uid);
          pendingReaderEnrollment = code != null;
          if (code != null) {
            try {
              await _claimReader(uid, code);
              doc = await userRef.get(const GetOptions(source: Source.server));
              pendingReaderEnrollment = false;
            } catch (_) {
              // Remain in the worker-specific retry flow. Never downgrade to
              // consumer enrollment when an invite is invalid or offline.
            }
          }
          if (!pendingReaderEnrollment && code == null && !doc.exists) {
            try {
              if (await _completeConsumerEnrollment(uid)) {
                doc =
                    await userRef.get(const GetOptions(source: Source.server));
              }
            } catch (_) {
              // Without a unique or available match, show only the generator picker.
            }
          }
        }
        apply(doc);
      }
      if (!mounted || _auth.currentUser?.uid != uid) return;
      _profileSub =
          retryFirestore(() => _db.collection('users').doc(uid).snapshots())
              .listen(apply, onError: (_) {
        if (mounted && _auth.currentUser?.uid == uid) {
          state = state.copyWith(
              loading: false, error: 'تعذّر تحميل الحساب. حاول مجدداً.');
        }
      });
    } catch (_) {
      if (mounted && _auth.currentUser?.uid == uid) {
        state = state.copyWith(
            loading: false, error: 'تعذّر تحميل الحساب. حاول مجدداً.');
      }
    }
  }

  // ── Public Methods ──────────────────────────────────────────────────────────

  /// Returns null on success, Arabic error message on failure.
  Future<String?> login(String email, String password) async {
    state = state.copyWith(loading: true, error: null);
    try {
      await credentials.loginEmail(email, password);
      // _loadAndCheckProfile is triggered by the auth listener
      return null;
    } on FirebaseAuthException catch (e) {
      final msg = credentialError(e);
      state = state.copyWith(loading: false, error: msg);
      return msg;
    } catch (error) {
      final msg = credentialError(error);
      state = state.copyWith(loading: false, error: msg);
      return msg;
    }
  }

  Future<void> enrollOwner(String name, String sector,
      {String phone = '', String idNumber = ''}) async {
    final user = _auth.currentUser;
    if (user == null || !credentials.verified) {
      throw const CredentialFailure('تحقق من البريد أولاً');
    }
    await TenantStore(_db, () => user.uid).enrollOwner(
        uid: user.uid,
        phone: phone,
        name: name,
        sector: sector,
        idNumber: idNumber.isEmpty ? null : idNumber,
        email: user.email!);
    await _loadAndCheckProfile(user.uid);
  }

  Future<void> enrollConsumer(String name, String gid,
      {String phone = '', String idNumber = ''}) async {
    final user = _auth.currentUser;
    if (user == null || !credentials.verified) {
      throw const CredentialFailure('تحقق من البريد أولاً');
    }
    await TenantStore(_db, () => user.uid).enrollConsumer(
        uid: user.uid,
        phone: phone,
        name: name,
        generatorId: gid,
        idNumber: idNumber.isEmpty ? null : idNumber,
        email: user.email!);
    await _loadAndCheckProfile(user.uid);
  }

  Future<bool> _completeConsumerEnrollment(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    final user = _auth.currentUser;
    if (user?.uid != uid || user?.email == null) return false;
    var generatorId = prefs.getString(pendingConsumerGeneratorIdKey(uid));
    if (generatorId == null) {
      // Preserve pending registrations started by the previous APK.
      final name = prefs.getString(pendingConsumerGeneratorKey(uid))?.trim();
      if (name == null || name.isEmpty) return false;
      final directory = await _db.collection('generatorDirectory')
          .where('status', isEqualTo: 'approved')
          .where('subscriptionStatus', isEqualTo: 'active')
          .get(const GetOptions(source: Source.server));
      final matches = directory.docs.where((entry) {
        final g = GeneratorAccount.fromMap(entry.id, entry.data());
        return g.available && g.name.trim().toLowerCase() == name.toLowerCase();
      }).toList();
      if (matches.length != 1) return false;
      generatorId = matches.single.id;
    }
    if (_auth.currentUser?.uid != uid) return false;
    await TenantStore(_db, () => _auth.currentUser?.uid).enrollConsumer(
        uid: uid, phone: '', name: 'مشترك', generatorId: generatorId,
        email: user!.email!);
    await prefs.remove(pendingConsumerGeneratorIdKey(uid));
    await prefs.remove(pendingConsumerGeneratorKey(uid));
    return true;
  }

  Future<String?> _readPendingReaderInvite(String uid) async {
    try {
      return (await SharedPreferences.getInstance())
          .getString(pendingReaderInviteKey(uid));
    } catch (_) {
      // An unavailable optional preference must not strand ordinary accounts.
      return null;
    }
  }

  Future<void> _claimReader(String uid, String code) async {
    final user = _auth.currentUser;
    if (user?.uid != uid ||
        !credentials.verified ||
        !validMeterInviteCode(code)) {
      throw const CredentialFailure('تحقق من البريد ورمز الدعوة أولاً');
    }
    final suffix = uid.length > 4 ? uid.substring(uid.length - 4) : uid;
    await MeteringRepository(
      TenantStore(_db, () => _auth.currentUser?.uid),
    ).join(
        uid: uid,
        email: user!.email!,
        code: code,
        name: 'عامل قراءة ($suffix)');
    try {
      await (await SharedPreferences.getInstance())
          .remove(pendingReaderInviteKey(uid));
    } catch (_) {
      // The transactional profile and consumed invite are authoritative.
    }
  }

  Future<void> retryReaderEnrollment(String code) async {
    final uid = _auth.currentUser?.uid;
    if (uid == null || !state.pendingReaderEnrollment) {
      throw const CredentialFailure('لا يوجد تسجيل عامل قراءة قيد الإكمال');
    }
    await _claimReader(uid, code);
    await _loadAndCheckProfile(uid);
  }

  Future<void> updateProfile(
      {String? name, String? address, String? phone, String? idNumber}) async {
    final uid = state.user?.uid;
    if (uid == null) throw const CredentialFailure('سجّل الدخول لحفظ البيانات');
    final data = <String, dynamic>{};
    if (name != null) data['name'] = name;
    if (address != null) data['address'] = address;
    final issue = contactError(phone ?? state.profile?.phone ?? '',
        idNumber ?? state.profile?.idNumber ?? '');
    if (issue != null) throw CredentialFailure(issue);
    if (phone != null) data['phone'] = normalizeMobile(phone);
    if (idNumber != null) data['idNumber'] = normalizeDigits(idNumber).trim();
    if (data.isNotEmpty) {
      final userRef = _db.collection('users').doc(uid);
      if (state.profile?.role == UserRole.meterReader &&
          name != null &&
          name != state.profile?.name) {
        // Keep the label the owner selects in bulk assignments in sync.
        final batch = _db.batch()
          ..update(userRef, data)
          ..update(_db.collection('meterStaff').doc(uid), {'name': name});
        await batch.commit();
      } else {
        await userRef.update(data);
      }
    }
  }

  Future<void> signOut() async {
    _profileSub?.cancel();
    await _auth.signOut();
    state = const AuthState(loading: false, startupResolved: true);
  }

  Future<void> reloadProfile() async {
    final uid = _auth.currentUser?.uid;
    if (uid != null) await _loadAndCheckProfile(uid);
  }

  void clearError() => state = state.copyWith(error: null);

  @override
  void dispose() {
    _startupTimer?.cancel();
    _authSub?.cancel();
    _profileSub?.cancel();
    super.dispose();
  }
}

final authProvider =
    StateNotifierProvider<AuthNotifier, AuthState>((ref) => AuthNotifier());
