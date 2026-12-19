import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:generator_portal/models/bill_model.dart';
import 'package:generator_portal/models/user_model.dart';
import 'package:generator_portal/providers/auth_provider.dart';
import 'package:generator_portal/providers/tenant_provider.dart';
import 'package:generator_portal/theme/portal_theme.dart';
import 'package:generator_portal/views/widgets/payment_form.dart';
import 'package:generator_portal/views/widgets/portal_number.dart';
import 'package:generator_portal/views/screens/consumer/bills_tab.dart';
import 'support/billing_fixture.dart';
import 'package:generator_portal/views/widgets/portal_keyboard.dart';
import 'package:generator_portal/views/screens/admin/subscriber_details_screen.dart';
import 'support/multi_auth_fixture.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('payment form to owner review ${brightness.name}', (t) async {
      final db = FakeFirebaseFirestore();
      for (final row in [('c', 'user'), ('o', 'generator_owner')]) {
        await db.collection('users').doc(row.$1).set({
          'name': row.$1,
          'role': row.$2,
          'status': 'approved',
          'subscriptionStatus': 'active',
          'generatorId': 'a'
        });
      }
      await db
          .collection('generators')
          .doc('a')
          .set({'status': 'approved', 'subscriptionStatus': 'active'});
      await db.collection('bills').doc('bill').set({
        'generatorId': 'a',
        'userId': 'c',
        'month': 'نوفمبر',
        'year': 2026,
        'amount': 100,
        'kwh': 50,
        'status': 'pending',
        'createdAt': 1
      });
      AuthState actor(String uid, UserRole role) => AuthState(
          user: PhoneUser(uid),
          profile: UserProfile(
              uid: uid,
              name: uid,
              role: role,
              generatorId: 'a',
              createdAt: DateTime(2026)),
          startupResolved: true,
          loading: false);
      final auth = MultiAuthFixture(actor('c', UserRole.consumer));
      t.view.physicalSize = const Size(430, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(ProviderScope(
          overrides: [
            firestoreProvider.overrideWithValue(db),
            authProvider.overrideWith((ref) => auth)
          ],
          child: MaterialApp(
              theme: buildPortalTheme(brightness),
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar')],
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate
              ],
              home: Builder(
                  builder: (context) => Scaffold(
                          body: Column(children: [
                        TextButton(
                            onPressed: () async {
                              final doc = await db
                                  .collection('bills')
                                  .doc('bill')
                                  .get();
                              if (context.mounted) {
                                showPortalFormSheet(
                                    context: context,
                                    builder: (_) => PaymentForm(
                                        bill:
                                            Bill.fromMap('bill', doc.data()!)));
                              }
                            },
                            child: const Text('فتح الدفع')),
                        TextButton(
                            onPressed: () async {
                              final doc = await db
                                  .collection('bills')
                                  .doc('bill')
                                  .get();
                              if (context.mounted) {
                                showPortalFormDialog(
                                    context: context,
                                    builder: (_) => ReceiptReviewDialog(
                                        bill: Bill.fromMap('bill', doc.data()!),
                                        subscriberName: 'مشترك'));
                              }
                            },
                            child: const Text('مراجعة'))
                      ]))))));
      await t.pumpAndSettle();
      await t.tap(find.text('فتح الدفع'));
      await t.pumpAndSettle();
      await t.enterText(find.byKey(const ValueKey('payment-amount')), '100');
      final method = find.byKey(const ValueKey('payment-method'));
      await t.ensureVisible(method);
      await t.tap(method);
      await t.pumpAndSettle();
      await t.tap(find.text('بنك فلسطين').last);
      await t.pumpAndSettle();
      await t.enterText(
          find.byKey(const ValueKey('payment-reference')), 'BANK-001');
      await t.ensureVisible(find.text('إرسال للمراجعة'));
      await t.tap(find.text('إرسال للمراجعة'));
      await t.pumpAndSettle();
      expect((await db.collection('bills').doc('bill').get()).data()?['status'],
          'pendingReview');
      auth.replace(actor('o', UserRole.admin));
      await t.pump();
      await t.tap(find.text('مراجعة'));
      await t.pumpAndSettle();
      expect(find.text('BANK-001'), findsOneWidget);
      expect(find.text('بنك فلسطين'), findsOneWidget);
      await t.ensureVisible(find.text('قبول'));
      await t.tap(find.text('قبول'));
      await t.pumpAndSettle();
      expect((await db.collection('bills').doc('bill').get()).data()?['status'],
          'paid');
      expect((await db.collection('alerts').get()).docs.length, 1);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
      'cycle invoice submits only the entered payment and shows approved remainder',
      (t) async {
    final fixture = BillingFixture();
    await fixture.seed();
    final rid = await fixture.closed();
    final invoice = fixture.db.collection('cycleBills').doc('${rid}_c');
    await invoice.update({'published': true});
    final auth = MultiAuthFixture(AuthState(
      user: PhoneUser('c'),
      profile: UserProfile(
          uid: 'c',
          name: 'مشترك',
          role: UserRole.consumer,
          generatorId: 'g',
          createdAt: DateTime(2026)),
      startupResolved: true,
      loading: false,
    ));
    t.view.physicalSize = const Size(430, 1050);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(ProviderScope(
      overrides: [
        firestoreProvider.overrideWithValue(fixture.db),
        authProvider.overrideWith((ref) => auth),
      ],
      child: MaterialApp(
        theme: buildPortalTheme(Brightness.dark),
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const Scaffold(body: BillsTab()),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text(PortalNumber.isolate('فاتورة جولة 2026-11-15')));
    await t.pumpAndSettle();
    final amount = find.byKey(const ValueKey('payment-amount'));
    expect(
        t
            .widget<TextField>(
                find.descendant(of: amount, matching: find.byType(TextField)))
            .controller!
            .text,
        '');
    final method = find.byKey(const ValueKey('payment-method'));
    await t.ensureVisible(method);
    await t.tap(method);
    await t.pumpAndSettle();
    expect(find.text('جوال بي'), findsOneWidget);
    expect(find.text('بنك فلسطين'), findsOneWidget);
    await t.tap(find.text('محفظة إلكترونية').last);
    await t.pumpAndSettle();
    final reference = find.byKey(const ValueKey('payment-reference'));
    await t.ensureVisible(reference);
    await t.enterText(reference, '00-AB');
    final send = find.text('إرسال للمراجعة');
    await t.ensureVisible(send);
    await t.tap(send);
    await t.pumpAndSettle();
    expect(find.text('أدخل مبلغ الدفعة الفعلي'), findsOneWidget);
    expect((await fixture.db.collection('cyclePayments').get()).docs, isEmpty);

    await t.ensureVisible(amount);
    await t.enterText(amount, '300');
    await t.ensureVisible(send);
    await t.tap(send);
    await t.pumpAndSettle();
    expect(find.text('المبلغ أكبر من المتبقي على الفاتورة'), findsOneWidget);
    expect((await fixture.db.collection('cyclePayments').get()).docs, isEmpty);

    await t.ensureVisible(amount);
    await t.enterText(amount, '40.25');
    await t.pump();
    expect(find.text('المتبقي بعد اعتماد الدفعة'), findsOneWidget);
    expect(find.text('₪239.75'), findsOneWidget);
    await t.ensureVisible(send);
    await t.tap(send);
    await t.pumpAndSettle();
    final payment =
        (await fixture.db.collection('cyclePayments').get()).docs.single;
    expect(payment.data()['amountAgorot'], 4025);
    expect(payment.data()['reference'], '00-AB');
    expect(payment.data()['method'], 'wallet');
    expect((await invoice.get()).data()?['paidAgorot'], 0);

    await fixture.owner.reviewPayment(payment.id, true);
    await t.pumpAndSettle();
    expect(find.text('مدفوعة جزئياً'), findsOneWidget);
    expect(find.text('المدفوع ₪40.25 · المتبقي ₪239.75'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
