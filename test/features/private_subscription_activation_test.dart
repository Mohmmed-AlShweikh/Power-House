import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/rounds/subscription_activation.dart';
import 'package:generator_portal/features/rounds/subscription_number.dart';
import 'package:generator_portal/services/tenant_store.dart';
import 'package:generator_portal/views/screens/consumer/subscription_activation_screen.dart';
import '../support/billing_fixture.dart';

const code = 'KP7YMH9X2QT6VJ4S';
const other = '5WDLX8GNR9TJQ422';
void main() {
  test(
    'case-insensitive private numbers; public/demo numbers do not unlock an account',
    () {
      expect(privateSubscriptionNumber(code), isTrue);
      expect(privateSubscriptionNumber('001'), isFalse);
      expect(privateSubscriptionNumber('ABC-0123'), isFalse);
      expect(privateSubscriptionNumber('A1A1A1A1A1A1A1A1'), isFalse);
      expect(
        subscriptionIndexKey('g', code),
        subscriptionIndexKey('g', ' ${code.toLowerCase()} '),
      );
      expect(
        subscriptionIndexKey('g', code),
        isNot(subscriptionIndexKey('h', code)),
      );
      expect(readerSafeSubscriptionNumber(code), isEmpty);
      expect(readerSafeSubscriptionNumber('001'), '001');
    },
  );

  test(
    'an early subscriber can retry, then bind the imported record exactly once',
    () async {
      final f = BillingFixture();
      await f.seed();
      await f.db.collection('users').doc('c2').set({
        'role': 'user',
        'status': 'approved',
        'subscriptionStatus': 'active',
        'generatorId': 'g',
      });
      final claim = SubscriptionActivationRepository(
        TenantStore(f.db, () => 'c'),
      );
      expect(await claim.claim('001'), SubscriptionActivationResult.waiting);
      expect(await claim.claim(code), SubscriptionActivationResult.waiting);
      expect(
        (await f.db.collection('billingLinks').doc('c').get()).exists,
        isFalse,
      );
      final legacyDemo = await f.owner.addSubscriber(
        name: 'تجربة',
        phone: '',
        address: '',
        number: '001',
        startingMilli: 0,
        bulkImport: true,
      );
      expect(
        (await f.owner.doc('billingSubscribers', legacyDemo).get())
            .data()?['activationKey'],
        isNull,
      );
      final sid = await f.owner.addSubscriber(
        name: 'تجريبي',
        phone: '',
        address: '',
        number: code,
        startingMilli: 21000,
        bulkImport: true,
      );
      final view = await f.owner.doc('readerSubscriberViews', sid).get();
      expect(view.data()?['number'], isEmpty);
      expect(
        await claim.claim(code.toLowerCase()),
        SubscriptionActivationResult.linked,
      );
      expect(await claim.claim(code), SubscriptionActivationResult.linked);
      expect(
        await SubscriptionActivationRepository(
          TenantStore(f.db, () => 'c2'),
        ).claim(code),
        SubscriptionActivationResult.waiting,
      );
      final link = await f.owner.doc('billingLinks', 'c').get();
      expect(link.data()?['subscriberId'], sid);
      expect(
        (await f.owner.doc('billingSubscribers', sid).get())
            .data()?['previousMilli'],
        21000,
      );
    },
  );

  test(
    'prepare imported decimal identifiers without changing their leading zeros',
    () async {
      final f = BillingFixture();
      await f.seed();
      final sid = await f.owner.addSubscriber(
        name: 'تجريبي',
        phone: '',
        address: '',
        number: '002',
        startingMilli: 21000,
        bulkImport: true,
      );
      expect(numericSubscriptionNumber('٠٠٢'), isTrue);
      expect(numericSubscriptionNumber('AB002'), isFalse);
      expect(numericSubscriptionNumber('1000'), isTrue);
      expect(numericSubscriptionNumber('103212'), isTrue);
      expect(
        subscriptionIndexKey('g', '002'),
        isNot(subscriptionIndexKey('g', '2')),
      );
      await f.owner.prepareNumericSubscription(
        sid,
        '  Owner-Verified@Example.Test ',
      );
      final key = subscriptionIndexKey('g', '002');
      final ticket = await f.owner.doc('subscriptionActivation', key).get();
      expect(ticket.data()?['authorizedEmail'], 'owner-verified@example.test');
      expect(ticket.data()?['claimedBy'], isEmpty);
      expect(
        (await f.owner.doc('billingSubscribers', sid).get()).data()?['number'],
        '002',
      );
      expect((await f.owner.doc('billingLinks', 'c').get()).exists, isFalse);
    },
  );

  test('direct numeric activation binds the existing unprepared Excel row',
      () async {
    final f = BillingFixture();
    await f.seed();
    final sid = await f.owner.addSubscriber(
      name: 'سارة',
      phone: '0590000002',
      address: 'غزة',
      number: '002',
      startingMilli: 32000,
      bulkImport: true,
    );
    final repo = SubscriptionActivationRepository(TenantStore(f.db, () => 'c'));
    expect(await repo.claim('2'), SubscriptionActivationResult.waiting);
    expect(await repo.claim('٠٠٢'), SubscriptionActivationResult.linked);
    final link = (await f.owner.doc('billingLinks', 'c').get()).data()!;
    final row = (await f.owner.doc('billingSubscribers', sid).get()).data()!;
    expect(link['subscriberId'], sid);
    expect(row['number'], '002');
    expect(row['phone'], '0590000002');
    expect(row['name'], 'سارة');
    expect(row['previousMilli'], 32000);
  });

  testWidgets(
    'single private number field and retry when record is not imported yet',
    (t) async {
      final f = BillingFixture();
      await f.seed();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            subscriptionActivationRepositoryProvider.overrideWithValue(
              SubscriptionActivationRepository(TenantStore(f.db, () => 'c')),
            ),
          ],
          child: const MaterialApp(
            locale: Locale('ar'),
            supportedLocales: [Locale('ar')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: SubscriptionActivationScreen(),
          ),
        ),
      );
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('رقم الاشتراك'), findsOneWidget);
      await t.enterText(find.byType(TextField), other);
      await t.tap(find.text('تفعيل الاشتراك').last);
      await t.pumpAndSettle();
      expect(find.text('اشتراكك بانتظار التفعيل'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    },
  );
}
