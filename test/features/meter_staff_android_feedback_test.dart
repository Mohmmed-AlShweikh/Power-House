import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/metering/screens.dart';
import 'package:generator_portal/features/rounds/providers.dart';
import 'package:generator_portal/features/rounds/repository.dart';
import 'package:generator_portal/models/generator_model.dart';
import 'package:generator_portal/models/user_model.dart';
import 'package:generator_portal/providers/auth_provider.dart';
import 'package:generator_portal/providers/tenant_provider.dart';
import 'package:generator_portal/services/tenant_store.dart';
import 'package:generator_portal/views/widgets/portal_button_progress.dart';

import '../support/billing_fixture.dart';
import '../support/multi_auth_fixture.dart';

class _PausedRepository extends RoundsRepository {
  _PausedRepository(super.store);

  final refresh = Completer<void>();
  final save = Completer<void>();
  int refreshCalls = 0;
  int saves = 0;

  @override
  Future<void> refreshReaderSubscriberViews() async {
    refreshCalls++;
    await refresh.future;
    await super.refreshReaderSubscriberViews();
  }

  @override
  Future<void> assignReaderBatch(Set<String> ids, String uid,
      {bool onlyUnassigned = false}) async {
    saves++;
    expect(onlyUnassigned, isTrue);
    await save.future;
    await super.assignReaderBatch(ids, uid, onlyUnassigned: onlyUnassigned);
  }
}

Future<void> _seedWorkers(BillingFixture f) async {
  await f.seed();
  for (final (uid, name) in [
    ('r', 'قارئ نشط'),
    ('other', 'عامل آخر مسند'),
  ]) {
    await f.db.collection('meterStaff').doc(uid).set({
      'name': name,
      'generatorId': 'g',
      'active': true,
    });
  }
}

Future<String> _add(BillingFixture f, String number, String name,
        {String readerUid = ''}) =>
    f.owner.addSubscriber(
      name: name,
      phone: '',
      address: '',
      number: number,
      startingMilli: 0,
      readerUid: readerUid,
    );

void main() {
  test('stale bulk assignment does not overwrite another reader', () async {
    final f = BillingFixture();
    await _seedWorkers(f);
    final sid = await _add(f, '001', 'مستورد بلا عامل');
    await f.owner.assignReaderBatch({sid}, 'other', onlyUnassigned: true);
    await expectLater(
      f.owner.assignReaderBatch({sid}, 'r', onlyUnassigned: true),
      throwsStateError,
    );
    await f.owner.assignReaderBatch({sid}, 'other', onlyUnassigned: true);
    expect(
      (await f.db.collection('billingSubscribers').doc(sid).get())
          .data()!['readerUid'],
      'other',
    );
    expect(
      (await f.db.collection('readerSubscriberViews').doc(sid).get())
          .data()!['readerUid'],
      'other',
    );
  });

  testWidgets('worker entry shows loading and assigns only unassigned records',
      (t) async {
    final f = BillingFixture();
    await _seedWorkers(f);
    final a = await _add(f, '001', 'أول مشترك');
    final b = await _add(f, '002', 'ثاني مشترك');
    await _add(f, '003', 'اشتراك مسند لعامل آخر', readerUid: 'other');
    await _add(f, '004', 'اشتراك مسند لنفس العامل', readerUid: 'r');
    final off = await _add(f, '005', 'اشتراك غير نشط');
    await f.db
        .collection('billingSubscribers')
        .doc(off)
        .update({'active': false});
    final repo = _PausedRepository(TenantStore(f.db, () => 'o'));
    final auth = MultiAuthFixture(AuthState(
      user: PhoneUser('o'),
      profile: UserProfile(
        uid: 'o',
        name: 'صاحب المولد',
        role: UserRole.admin,
        generatorId: 'g',
        createdAt: DateTime(2026),
      ),
      startupResolved: true,
      loading: false,
    ));
    t.view.physicalSize = const Size(340, 920);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(ProviderScope(
      overrides: [
        firestoreProvider.overrideWithValue(f.db),
        authProvider.overrideWith((ref) => auth),
        tenantAccessProvider.overrideWithValue(const AsyncData(GeneratorAccount(
          id: 'g',
          name: 'مولد',
          sector: 'حي',
          status: GeneratorApproval.approved,
        ))),
        roundsRepositoryProvider.overrideWithValue(repo),
      ],
      child: const MaterialApp(
        locale: Locale('ar'),
        supportedLocales: [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: MeterStaffScreen(),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('تحديث قوائم العرض للعمال'));
    await t.pump();
    expect(find.text('جارٍ التحديث…'), findsOneWidget);
    expect(
        t
            .widget<TextButton>(
                find.widgetWithText(TextButton, 'جارٍ التحديث…'))
            .onPressed,
        isNull);
    expect(repo.refreshCalls, 1);
    repo.refresh.complete();
    await t.pumpAndSettle();
    expect(find.text('تم تحديث قوائم العرض للعمال'), findsOneWidget);

    final staff = find
        .ancestor(of: find.text('قارئ نشط'), matching: find.byType(Column))
        .first;
    final assign =
        find.descendant(of: staff, matching: find.text('إسناد مشتركين'));
    await t.ensureVisible(assign);
    await t.tap(assign);
    await t.pumpAndSettle();
    expect(find.text('أول مشترك'), findsOneWidget);
    expect(find.text('ثاني مشترك'), findsOneWidget);
    expect(find.text('اشتراك مسند لعامل آخر'), findsNothing);
    expect(find.text('اشتراك مسند لنفس العامل'), findsNothing);
    expect(find.text('اشتراك غير نشط'), findsNothing);
    await t.tap(find.text('تبديل تحديد كل نتائج البحث'));
    await t.pumpAndSettle();
    await t.tap(find.text('إسناد المحددين (2)'));
    await t.pump();
    expect(find.byType(PortalButtonProgress), findsOneWidget);
    expect(
        t
            .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'جارٍ الإسناد…'))
            .onPressed,
        isNull);
    expect(repo.saves, 1);
    repo.save.complete();
    await t.pumpAndSettle();
    expect(find.text('تم إسناد المشتركين'), findsOneWidget);
    for (final sid in [a, b]) {
      expect(
        (await f.db.collection('billingSubscribers').doc(sid).get())
            .data()!['readerUid'],
        'r',
      );
    }
    expect(t.takeException(), isNull);
  });
}
