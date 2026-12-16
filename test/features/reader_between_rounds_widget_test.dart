import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/metering/screens.dart';
import 'package:generator_portal/models/generator_model.dart';
import 'package:generator_portal/models/user_model.dart';
import 'package:generator_portal/providers/auth_provider.dart';
import 'package:generator_portal/providers/tenant_provider.dart';
import 'package:generator_portal/views/widgets/portal_components.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/billing_fixture.dart';
import '../support/multi_auth_fixture.dart';

void main() {
  testWidgets(
      'closed round shows only assigned search results and no write action',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final fixture = BillingFixture();
    await fixture.seed();
    final db = fixture.db;
    final round = db.collection('readerRounds').doc('g');
    await round
        .set({'generatorId': 'g', 'roundId': 'past', 'status': 'closed'});
    for (final (id, reader, name, number) in [
      ('s1', 'r', 'مشترك معيّن', '001'),
      ('s2', 'other', 'مشترك خاص بعامل آخر', '002'),
    ]) {
      await db.collection('readerSubscriberViews').doc(id).set({
        'generatorId': 'g',
        'readerUid': reader,
        'name': name,
        'number': number,
        'previousMilli': 123000,
      });
    }
    await db.collection('meterReadings').doc('past_s1').set({
      'generatorId': 'g',
      'readerUid': 'r',
      'updatedBy': 'r',
      'roundId': 'past',
      'updatedAt': Timestamp.fromDate(DateTime(2026, 12, 16)),
    });

    final auth = MultiAuthFixture(AuthState(
      user: PhoneUser('r'),
      profile: UserProfile(
        uid: 'r',
        name: 'قارئ',
        generatorId: 'g',
        role: UserRole.meterReader,
        createdAt: DateTime(2026),
      ),
      loading: false,
      startupResolved: true,
    ));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        firestoreProvider.overrideWithValue(db),
        authProvider.overrideWith((ref) => auth),
        tenantAccessProvider.overrideWithValue(const AsyncData(GeneratorAccount(
          id: 'g',
          name: 'مولد',
          sector: 'حي',
          status: GeneratorApproval.approved,
        ))),
      ],
      child: const MaterialApp(
        locale: Locale('ar'),
        supportedLocales: [Locale('ar')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: MeterReaderScreen(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('لا توجد جولة قراءة مفتوحة'), findsOneWidget);
    expect(find.textContaining('عدد المشتركين الذين قرأت عداداتهم: 1'),
        findsOneWidget);
    expect(find.textContaining('تاريخ آخر قراءة'), findsOneWidget);
    expect(
        tester
            .widget<PortalActionButton>(find.byType(PortalActionButton))
            .onPressed,
        isNull);
    expect(find.text('مشترك معيّن'), findsOneWidget);
    expect(find.text('مشترك خاص بعامل آخر'), findsNothing);
    await tester.enterText(find.byType(TextField), '002');
    await tester.pumpAndSettle();
    expect(find.text('لا توجد عدادات تطابق البحث'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '001');
    await tester.pumpAndSettle();
    expect(find.text('مشترك معيّن'), findsOneWidget);

    await db.collection('meterAssignments').doc('fresh_s1').set({
      'generatorId': 'g',
      'roundId': 'fresh',
      'readerUid': 'r',
      'name': 'مشترك معيّن',
      'number': '001',
      'address': 'حي',
      'previousMilli': 123000,
    });
    await round.set({'generatorId': 'g', 'roundId': 'fresh', 'status': 'open'});
    await tester.pumpAndSettle();
    expect(find.textContaining('لا توجد جولة قراءة مفتوحة'), findsNothing);
    expect(find.textContaining('العدادات الجاهزة للقراءة: 1'), findsOneWidget);
    expect(find.textContaining('فُتحت جولة قراءة جديدة، لديك 1 مشتركاً'),
        findsOneWidget);
  });
}
