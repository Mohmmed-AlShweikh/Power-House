import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:generator_portal/config/auth_redirect.dart';
import 'package:generator_portal/models/generator_model.dart';
import 'package:generator_portal/models/user_model.dart';
import 'package:generator_portal/providers/auth_provider.dart';
import 'package:generator_portal/providers/enrollment_provider.dart';
import 'package:generator_portal/providers/tenant_provider.dart';
import 'package:generator_portal/theme/portal_theme.dart';
import 'package:generator_portal/views/screens/account_status_screen.dart';
import 'package:generator_portal/views/screens/generator_requests_screen.dart';
import 'package:generator_portal/views/screens/enrollment_form_screen.dart';
import 'support/multi_auth_fixture.dart';
import 'support/credential_fakes.dart';
import 'package:generator_portal/services/credential_service.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  const a = GeneratorAccount(
      id: 'a',
      name: 'مولد النور',
      sector: 'الرمال',
      status: GeneratorApproval.approved,
      ownerUid: 'PRIVATE_OWNER');
  Future<void> boot(WidgetTester tester, Widget child, Brightness brightness,
      {MultiAuthFixture? auth,
      UserRole role = UserRole.consumer,
        AsyncValue<List<GeneratorAccount>>? requests,
      AsyncValue<GeneratorAccount>? tenant,
      FakeFirebaseFirestore? db}) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
        overrides: [
          authProvider.overrideWith((ref) =>
              auth ??
              MultiAuthFixture(AuthState(
                  user: PhoneUser('test'),
                  startupResolved: true,
                  loading: false))),
          credentialServiceProvider.overrideWithValue(FakeCredentials()),
          enrollmentRoleProvider.overrideWith((ref) => role),
          if (requests != null)
            generatorRequestsProvider.overrideWith((ref) => requests.when(
                data: (d) => Stream.value(d),
                error: (e, s) => Stream.error(e, s),
                loading: () => const Stream.empty())),
          tenantAccessProvider.overrideWithValue(tenant),
          if (db != null) firestoreProvider.overrideWithValue(db),
          if (db == null)
            ownerNameProvider
                .overrideWith((ref, uid) => Stream.value('مالك المولد')),
        ],
        child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate
            ],
            theme: buildPortalTheme(brightness),
            home: child)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    final target = find.text(text);
    if (target.evaluate().isEmpty) {
      await tester.scrollUntilVisible(target, 180,
          scrollable: find.byType(Scrollable).first);
    }
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    testWidgets(
        'owner form uses verified email and submits generator/sector ${brightness.name}',
        (tester) async {
      final auth = MultiAuthFixture(AuthState(
          user: PhoneUser('new'),
          needsRegistration: true,
          startupResolved: true,
          loading: false));
      await boot(tester, const EnrollmentFormScreen(), brightness,
          auth: auth, role: UserRole.admin);
      await tester.enterText(find.byType(TextField).first, 'مولد الحي');
      await tester.enterText(find.widgetWithText(TextField,'هاتف التواصل (مطلوب)'), '٠٥٩١٢٣٤٥٦٧');
      await tester.enterText(find.byType(TextField).last, 'الرمال');
      await tapText(tester, 'تقديم الطلب');
      expect(auth.submittedName, 'مولد الحي');
      expect(auth.submittedSector, 'الرمال');
    });
    testWidgets('pending/rejected status includes reason ${brightness.name}',
        (tester) async {
      final profile = UserProfile(
          uid: 'a',
          name: 'مولد',
          generatorId: 'a',
          role: UserRole.admin,
          approvalStatus: ApprovalStatus.rejected,
          rejectionReason: 'القطاع غير متاح',
          createdAt: DateTime(2026));
      await boot(tester, const AccountStatusScreen(), brightness,
          auth: MultiAuthFixture(AuthState(
              user: PhoneUser('a'),
              profile: profile,
              loading: false,
              startupResolved: true)),
          tenant: const AsyncData(GeneratorAccount(
              id: 'a',
              name: 'مولد',
              sector: 'الرمال',
              status: GeneratorApproval.rejected)));
      expect(find.text('لم تتم الموافقة على الطلب'), findsOneWidget);
      expect(find.text('القطاع غير متاح'), findsOneWidget);
    });
  }
  for (final role in [UserRole.admin]) {
    testWidgets('pending ${role.name} explains the correct reviewer',
        (tester) async {
      final profile = UserProfile(
          uid: 'pending',
          name: 'طلب',
          generatorId: 'a',
          role: role,
          approvalStatus: ApprovalStatus.pending,
          createdAt: DateTime(2026));
      await boot(tester, const AccountStatusScreen(), Brightness.light,
          auth: MultiAuthFixture(AuthState(
              user: PhoneUser('pending'),
              profile: profile,
              loading: false,
              startupResolved: true)),
          tenant: const AsyncData(a));
      expect(
          find.text('طلب المولد قيد المراجعة من المشرف العام'),
          findsOneWidget);
    });
  }
  for (final state in ['empty', 'loading', 'error']) {
    testWidgets('generator requests $state states', (tester) async {
      final AsyncValue<List<GeneratorAccount>> fixture = state == 'empty'
          ? const AsyncData([])
          : state == 'loading'
              ? const AsyncLoading()
              : AsyncError(StateError('offline'), StackTrace.empty);
      await boot(tester, const GeneratorRequestsScreen(), Brightness.dark,
          requests: fixture);
      if (state == 'empty') {
        expect(find.text('لا توجد طلبات مولدات'), findsOneWidget);
      }
      if (state == 'loading') {
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
      }
      if (state == 'error') {
        expect(find.text('تعذّر تحميل طلبات المولدات'), findsOneWidget);
      }
    });
  }
  testWidgets(
      'super-admin approval UI updates private and public records locally',
      (tester) async {
    final db = FakeFirebaseFirestore();
    await db.collection('users').doc('sa').set({'role': 'super_admin'});
    await db.collection('users').doc('a').set(
        {'role': 'generator_owner', 'generatorId': 'a', 'status': 'pending'});
    await db.collection('generators').doc('a').set({
      'name': 'مولد',
      'sector': 'الرمال',
      'ownerUid': 'a',
      'status': 'pending',
      'subscriptionStatus': 'active'
    });
    final auth = MultiAuthFixture(AuthState(
        user: PhoneUser('sa'),
        profile: UserProfile(
            uid: 'sa',
            name: 'مشرف',
            role: UserRole.superAdmin,
            createdAt: DateTime(2026)),
        loading: false,
        startupResolved: true));
    await boot(tester, const GeneratorRequestsScreen(), Brightness.light,
        auth: auth, db: db);
    await tapText(tester, 'موافقة');
    expect(
        (await db.collection('generatorDirectory').doc('a').get())
            .data()!['status'],
        'approved');
    expect((await db.collection('users').doc('a').get()).data()!['status'],
        'approved');
    expect(find.text('مقبول'), findsOneWidget);
    await tapText(tester, 'تعليق المولد');
    await tester.enterText(find.byType(TextField).last, 'سبب الإيقاف');
    await tapText(tester, 'تأكيد الإيقاف');
    expect(find.text('موقوف'), findsOneWidget);
    await tapText(tester, 'إعادة التفعيل');
    expect(find.text('مقبول'), findsOneWidget);
    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    // Cancel must not write, then confirm the actual change.
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(
        (await db.collection('generatorDirectory').doc('a').get())
            .data()!['subscriptionStatus'],
        'active');
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تأكيد'));
    await tester.pumpAndSettle();
    expect(
        (await db.collection('generatorDirectory').doc('a').get())
            .data()!['subscriptionStatus'],
        'inactive');
  });
  testWidgets(
      'all owner review states remain listed and support search and status filter',
      (tester) async {
    final generators = GeneratorApproval.values
        .map((status) => GeneratorAccount(
            id: status.name,
            name: 'مولد ${status.name}',
            sector: 'الرمال',
            status: status))
        .toList();
    await boot(tester, const GeneratorRequestsScreen(), Brightness.light,
        requests: AsyncData(generators));
    final search = find.byType(TextField);
    await tester.enterText(search, 'suspended');
    await tester.pumpAndSettle();
    expect(find.text('مولد suspended'), findsOneWidget);
    expect(find.text('مولد pending'), findsNothing);
    await tester.enterText(search, '');
    await tester.tap(find.byType(DropdownButtonFormField<GeneratorApproval?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مرفوض').last);
    await tester.pumpAndSettle();
    expect(find.text('مولد rejected'), findsOneWidget);
    expect(find.text('مولد pending'), findsNothing);
    expect(find.text('مولد approved'), findsNothing);
    expect(find.text('مولد suspended'), findsNothing);
    await tester.enterText(search, 'غير موجود');
    await tester.pumpAndSettle();
    expect(find.text('لا توجد نتائج مطابقة'), findsOneWidget);
  });
  testWidgets('verified consumer onboarding presents QR claim instead of requests', (tester) async {
    final auth = MultiAuthFixture(AuthState(
      user: PhoneUser('consumer'), needsRegistration: true,
      startupResolved: true, loading: false,
    ));
    await boot(tester, const EnrollmentFormScreen(), Brightness.light, auth: auth);
    expect(find.text('ربط اشتراكي'), findsOneWidget);
    expect(find.text('مسح رمز QR'), findsOneWidget);
    expect(find.text('رقم الاشتراك'), findsOneWidget);
    expect(find.text('تقديم الطلب'), findsNothing);
  });

  test('enrollment/pending/suspended transitions are gated before role homes',
      () {
    final profile = UserProfile(
        uid: 'c',
        name: 'أحمد',
        generatorId: 'a',
        role: UserRole.consumer,
        createdAt: DateTime(2026));
    String? redirect(
            {UserProfile? p,
            bool registration = false,
            bool tenantLoading = false,
            bool available = true}) =>
        authRedirect(
            path: '/consumer',
            startupResolved: true,
            loading: false,
            loggedIn: true,
            profile: p,
            needsRegistration: registration,
            tenantLoading: tenantLoading,
            tenantAvailable: available);
    expect(redirect(registration: true), '/onboarding');
    expect(
        redirect(p: profile.copyWith(approvalStatus: ApprovalStatus.pending)),
        '/link-subscription');
    expect(redirect(p: profile.copyWith(subscriptionStatus: SubscriptionStatus.inactive)),
        '/account-status');
    expect(redirect(p: UserProfile.fromMap(profile.uid, {
      ...profile.toMap(), 'subscriptionStatus': 'inactive', 'subscriptionUnlinked': true,
    })), '/link-subscription');
    expect(redirect(p: profile, tenantLoading: true), '/splash');
    expect(redirect(p: profile, available: false), '/account-status');
    expect(redirect(p: profile), isNull);
  });
}
