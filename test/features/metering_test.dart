import 'package:flutter_test/flutter_test.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:generator_portal/features/metering/repository.dart';
import 'package:generator_portal/features/metering/models.dart';
import 'package:generator_portal/services/tenant_store.dart';
import 'package:generator_portal/models/user_model.dart';
import 'package:generator_portal/config/auth_redirect.dart';

void main() {
  test(
      'between-round assignment projection contains no phone or billing fields',
      () {
    final projected = readerSubscriberView({
      'generatorId': 'g',
      'readerUid': 'r',
      'name': 'مشترك تجريبي',
      'number': '001',
      'previousMilli': 30123,
      'phone': '0590000001',
      'userId': 'consumer',
      'address': 'private',
      'outstandingAgorot': 5000
    });
    expect(
        projected.keys,
        unorderedEquals(
            ['generatorId', 'readerUid', 'name', 'number', 'previousMilli']));
    final item = ReaderSubscriber.fromMap(projected);
    expect(item.matches('001'), true);
    expect(item.matches('059'), false);
    expect(item.previousMilli, 30123);
    final protected = readerSubscriberView({
      ...projected,
      'number': '003',
      'activationKey': 'claimed-key',
    });
    expect(protected['number'], isEmpty);
    expect(protected.keys, unorderedEquals(projected.keys));
  });

  test('unclaimed worker does not land in subscriber onboarding', () {
    expect(
        authRedirect(
            path: '/onboarding',
            startupResolved: true,
            loading: false,
            loggedIn: true,
            profile: null,
            needsRegistration: true,
            pendingReaderEnrollment: true),
        '/reader-registration-retry');
  });

  test(
    'one-use invitation and revocation retain worker identity without money',
    () async {
      final db = FakeFirebaseFirestore();
      await db.collection('users').doc('o').set({
        'role': 'generator_owner',
        'status': 'approved',
        'generatorId': 'g',
      });
      await db.collection('generators').doc('g').set({
        'status': 'approved',
        'subscriptionStatus': 'active',
      });
      final owner = MeteringRepository(TenantStore(db, () => 'o'));
      final code = await owner.invite();
      expect(code.length, 32);
      await MeteringRepository(
        TenantStore(db, () => 'r'),
      ).join(uid: 'r', email: 'r@example.test', code: code, name: 'عامل');
      expect(
        (await db.collection('users').doc('r').get()).data()!['role'],
        'meter_reader',
      );
      await expectLater(
        MeteringRepository(
          TenantStore(db, () => 'r2'),
        ).join(uid: 'r2', email: 'x@example.test', code: code, name: 'عامل'),
        throwsStateError,
      );
      await owner.revokeReader('r');
      expect(
        (await db.collection('users').doc('r').get()).data()!['status'],
        'suspended',
      );
      await owner.restoreReader('r');
      expect(
        (await db.collection('users').doc('r').get()).data()!['status'],
        'approved',
      );
      expect(
        (await db.collection('meterStaff').doc('r').get()).data()!['active'],
        true,
      );
      expect(
        (await db.collection('meterInvites').doc(code).get()).data()!['usedBy'],
        'r',
      );
    },
  );
  test('reader routing and abnormal reading validation', () {
    final p = UserProfile(
      uid: 'r',
      name: 'عامل',
      generatorId: 'g',
      role: UserRole.meterReader,
      createdAt: DateTime(2026),
    );
    expect(
      authRedirect(
        path: '/consumer',
        startupResolved: true,
        loading: false,
        loggedIn: true,
        profile: p,
      ),
      '/reader',
    );
    const row = MeterAssignment(
      id: 'x',
      generatorId: 'g',
      readerUid: 'r',
      roundId: 'q',
      name: 'اسم',
      address: 'حي',
      number: '1',
      previousMilli: 20000,
      averageMilli: 1000,
    );
    expect(row.abnormal(23000), false);
    expect(row.abnormal(23001), true);
    expect(row.toMap().containsKey('priceAgorot'), false);
  });
}
