import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/rounds/screens.dart';
import 'package:generator_portal/models/generator_model.dart';
import 'package:generator_portal/models/user_model.dart';
import 'package:generator_portal/providers/auth_provider.dart';
import 'package:generator_portal/providers/tenant_provider.dart';
import 'package:generator_portal/theme/portal_theme.dart';
import 'package:generator_portal/theme/portal_tokens.dart';
import 'package:generator_portal/views/screens/consumer/readings_tab.dart';
import 'package:generator_portal/views/screens/consumer/usage_tab.dart';
import 'package:generator_portal/views/widgets/portal_number.dart';
import 'package:generator_portal/views/widgets/portal_components.dart';

import '../support/multi_auth_fixture.dart';

void main() {
  setUpAll(() async {
    final arabic = FontLoader('PortalArabic');
    for (final weight in ['Regular', 'SemiBold', 'Bold']) {
      arabic
          .addFont(rootBundle.load('assets/fonts/NotoSansArabic-$weight.ttf'));
    }
    await arabic.load();
  });
  testWidgets('legacy user sees published cycle and manual usage without link',
      (t) async {
    final db = FakeFirebaseFirestore();
    await putCycle(db, 'published', current: 23500);
    await putCycle(db, 'draft', current: 94000, published: false);
    await putCycle(db, 'other-tenant', current: 95000, generator: 'other');
    await putCycle(db, 'other-consumer', current: 96000, user: 'other');
    await db.collection('bills').doc('manual').set({
      'generatorId': 'g',
      'userId': 'c',
      'year': 2026,
      'month': 'ديسمبر',
      'amount': 78,
      'kwh': 2.6,
      'status': 'paid',
      'createdAt': DateTime.utc(2026, 12, 16).millisecondsSinceEpoch,
      'billingSnapshot': {'previousMilli': 0, 'currentMilli': 2600},
    });
    await db.collection('bills').doc('legacy-mirror').set({
      'generatorId': 'g',
      'userId': 'c',
      'roundBillId': 'published',
      'year': 2026,
      'month': 'ديسمبر',
      'amount': 98,
      'kwh': 98,
      'createdAt': DateTime.utc(2026, 12, 16).millisecondsSinceEpoch,
    });
    await mount(t, db, const ConsumerReadingsTab());
    expect(find.text('23.500'), findsOneWidget);
    expect(find.text('2.600'), findsOneWidget);
    expect(find.text('الاستهلاك من الفواتير اليدوية'), findsOneWidget);
    expect(find.text('القراءة السابقة'), findsOneWidget);
    for (final hidden in ['0.000', '94.000', '95.000', '96.000', '98.000']) {
      expect(find.text(hidden), findsNothing);
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('linked raw reading and its corrected bill produce one row',
      (t) async {
    final db = FakeFirebaseFirestore();
    await db.collection('billingLinks').doc('c').set({
      'generatorId': 'g',
      'subscriberId': 'subscriber-c',
      'activationKey': 'test-key',
    });
    await putCycle(db, 'corrected', user: '', current: 53400, revision: 1);
    await db.collection('meterReadings').doc('corrected').set({
      'generatorId': 'g',
      'subscriberId': 'subscriber-c',
      'previousMilli': 10000,
      'currentMilli': 55400,
      'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 12, 14)),
    });
    await db.collection('meterReadings').doc('latest').set({
      'generatorId': 'g',
      'subscriberId': 'subscriber-c',
      'previousMilli': 53400,
      'currentMilli': 67300,
      'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 12, 17)),
    });
    await db.collection('meterReadings').doc('unrelated').set({
      'generatorId': 'g',
      'subscriberId': 'another-subscriber',
      'previousMilli': 10000,
      'currentMilli': 55300,
    });
    await mount(t, db, const ConsumerReadingsTab());
    expect(find.text('القراءة الحالية'), findsNWidgets(2));
    expect(find.text('53.400'), findsNWidgets(2));
    expect(find.text('67.300'), findsOneWidget);
    expect(find.text('55.400'), findsNothing);
    expect(find.text('55.300'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('a saved reading appears while this tab is open, before billing',
      (t) async {
    final db = FakeFirebaseFirestore();
    await db.collection('billingLinks').doc('c').set({
      'generatorId': 'g',
      'subscriberId': 'subscriber-c',
      'activationKey': 'test-key',
    });
    await putCycle(db, 'older', user: '', current: 53400);
    await mount(t, db, const ConsumerReadingsTab());
    expect(find.text('53.400'), findsOneWidget);

    final raw = db.collection('meterReadings');
    await raw.doc('open_round_subscriber-c').set({
      'generatorId': 'g',
      'subscriberId': 'subscriber-c',
      'previousMilli': 53400,
      'currentMilli': 67300,
      'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 17)),
    });
    await raw.doc('wrong_tenant').set({
      'generatorId': 'other',
      'subscriberId': 'subscriber-c',
      'previousMilli': 10000,
      'currentMilli': 60500,
    });
    await t.pumpAndSettle();
    expect(find.text('67.300'), findsOneWidget);
    expect(find.text('2026-12-17'), findsOneWidget);
    expect(find.text('القراءة الحالية'), findsNWidgets(2));
    expect(find.text('60.500'), findsNothing);
    expect((await db.collection('cycleBills').get()).size, 1);

    await putCycle(db, 'open_round_subscriber-c', user: '', current: 67300);
    await t.pumpAndSettle();
    expect(find.text('67.300'), findsOneWidget);
    expect(find.text('2026-12-17'), findsOneWidget);
    expect(find.text('القراءة الحالية'), findsNWidgets(2));
    expect(t.takeException(), isNull);
  });

  testWidgets('usage shows real meter differences before and after billing',
      (t) async {
    final db = FakeFirebaseFirestore();
    await db.collection('billingLinks').doc('c').set({
      'generatorId': 'g',
      'subscriberId': 'subscriber-c',
      'activationKey': 'test-key',
    });
    await db.collection('billingSettings').doc('g').set({'unitName': 'كيلو'});
    await mount(t, db, const UsageTab());
    expect(find.text('لا توجد بيانات استهلاك بعد'), findsOneWidget);
    final raw = db.collection('meterReadings');
    await raw.doc('round1').set({
      'generatorId': 'g',
      'subscriberId': 'subscriber-c',
      'previousMilli': 10000,
      'currentMilli': 10500,
      'updatedAt': Timestamp.now(),
    });
    await raw.doc('foreign').set({
      'generatorId': 'g',
      'subscriberId': 'someone-else',
      'previousMilli': 10000,
      'currentMilli': 90000,
      'updatedAt': Timestamp.now(),
    });
    await t.pumpAndSettle();
    expect(
        find.byWidgetPredicate((w) =>
            w is PortalNumber &&
            w.textAlign == null &&
            w.value == '0.500 كيلو'),
        findsOneWidget);
    await t.tap(find.text('يومي'));
    await t.pumpAndSettle();
    expect(
        t
            .widget<ConsumerUsageLineChart>(find.byType(ConsumerUsageLineChart))
            .points
            .single
            .value,
        .5);
    await putCycle(db, 'round1', current: 10500, user: '');
    final cycle = db.collection('cycleBills').doc('round1');
    await cycle.update({
      'snapshot.minimumApplied': true,
      'snapshot.settings.minimumUnitsMilli': 1500,
      'snapshot.settings.unitName': 'كيلو',
    });
    await t.pumpAndSettle();
    expect(
        find.byWidgetPredicate((w) =>
            w is PortalNumber &&
            w.textAlign == null &&
            w.value == '0.500 كيلو'),
        findsOneWidget);
    expect(
        t
            .widget<ConsumerUsageLineChart>(find.byType(ConsumerUsageLineChart))
            .points
            .single
            .value,
        .5);
    await cycle.update({
      'revision': 1,
      'snapshot.currentMilli': 10750,
      'snapshot.differenceMilli': 750,
    });
    await t.pumpAndSettle();
    expect(
        find.byWidgetPredicate((w) =>
            w is PortalNumber &&
            w.textAlign == null &&
            w.value == '0.750 كيلو'),
        findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('legacy usage includes published cycle without a manual invoice',
      (t) async {
    final db = FakeFirebaseFirestore();
    await putCycle(db, 'published', current: 12000);
    await putCycle(db, 'unpublished', current: 48000, published: false);
    await putCycle(db, 'other', current: 65000, user: 'someone-else');
    await mount(t, db, const UsageTab());
    expect(
        find.byWidgetPredicate((w) =>
            w is PortalNumber &&
            w.textAlign == null &&
            w.value == '2.000 وحدة'),
        findsOneWidget);
    expect(
        t
            .widget<ConsumerUsageLineChart>(find.byType(ConsumerUsageLineChart))
            .points
            .single
            .value,
        2);
    expect(t.takeException(), isNull);
  });

  testWidgets('statement spaces cards, labels both readings and groups actions',
      (t) async {
    final db = FakeFirebaseFirestore();
    await putCycle(db, 'first', current: 1420000, previous: 1400000);
    await putCycle(db, 'second', current: 1252000, previous: 1200000);
    await mount(t, db, const CycleStatementScreen(), role: UserRole.admin);
    expect(find.text('القراءة السابقة'), findsNWidgets(2));
    expect(find.text('القراءة الحالية'), findsNWidgets(2));
    expect(find.text('1400.000'), findsOneWidget);
    final panels = find.byType(PortalPanel);
    expect(panels, findsNWidgets(2));
    expect(t.getTopLeft(panels.last).dy - t.getBottomLeft(panels.first).dy,
        PortalTokens.md);
    final pay = t.getTopLeft(find.text('تسجيل دفعة').first);
    final correct = t.getTopLeft(find.text('تصحيح القراءة').first);
    expect(pay.dy, correct.dy,
        reason: 'actions share the same row when they fit');
    expect(t.takeException(), isNull);

    t.view.physicalSize = const Size(320, 1200);
    await t.pumpAndSettle();
    expect(t.takeException(), isNull,
        reason: 'narrow RTL screen has no overflow');
  });
}

Future<void> putCycle(
  FakeFirebaseFirestore db,
  String id, {
  required int current,
  int previous = 10000,
  bool published = true,
  int revision = 0,
  String generator = 'g',
  String user = 'c',
}) =>
    db.collection('cycleBills').doc(id).set({
      'generatorId': generator,
      'subscriberId': 'subscriber-c',
      'userId': user,
      'published': published,
      'revision': revision,
      'name': 'مشترك تجريبي',
      'amountAgorot': 42000,
      'paidAgorot': 0,
      'pendingPaymentId': '',
      'date': DateTime.utc(2026, 12, 16).millisecondsSinceEpoch,
      'snapshot': {
        'settings': <String, dynamic>{},
        'previousMilli': previous,
        'currentMilli': current,
        'differenceMilli': current - previous,
        'minimumApplied': false,
      },
    });

Future<void> mount(
  WidgetTester t,
  FakeFirebaseFirestore db,
  Widget screen, {
  UserRole role = UserRole.consumer,
}) async {
  t.view.physicalSize = const Size(430, 1200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final uid = role == UserRole.admin ? 'o' : 'c';
  await t.pumpWidget(ProviderScope(
    overrides: [
      firestoreProvider.overrideWithValue(db),
      authProvider.overrideWith(
        (_) => MultiAuthFixture(
          AuthState(
            user: PhoneUser(uid),
            profile: UserProfile(
              uid: uid,
              name: 'حساب تجريبي',
              generatorId: 'g',
              role: role,
              createdAt: DateTime(2026),
            ),
            loading: false,
            startupResolved: true,
          ),
        ),
      ),
      tenantAccessProvider.overrideWithValue(
        const AsyncData(
          GeneratorAccount(
            id: 'g',
            name: 'مولد',
            sector: 'حي',
            status: GeneratorApproval.approved,
          ),
        ),
      ),
    ],
    child: MaterialApp(
      theme: buildPortalTheme(Brightness.light),
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(body: screen),
      ),
    ),
  ));
  await t.pumpAndSettle();
}
