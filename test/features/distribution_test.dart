import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/distribution/repository.dart';
import 'package:generator_portal/services/tenant_store.dart';
import '../support/billing_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('subscription activated after publication receives the old invoice alert on resume once', () async {
    final f = BillingFixture();
    await f.seed();
    final sid = await f.owner.addSubscriber(
      name: 'مشترك', phone: '', address: '', number: '003', startingMilli: 0,
    );
    final rid = await f.owner.openRound(DateTime.utc(2026, 12, 17));
    await f.owner.ownerReading(rid, sid, 1400);
    await f.owner.closeRound(rid);
    final repo = DistributionRepository(TenantStore(f.db, () => 'o'));
    expect((await repo.publish(rid)).notified, 0);
    // Direct activation deliberately does not rewrite existing bills.
    await f.db.collection('billingSubscribers').doc(sid).update({'userId': 'c'});
    final bid = '${rid}_$sid';
    expect((await f.db.collection('cycleBills').doc(bid).get()).data()!['userId'], '');
    expect((await repo.publish(rid)).notified, 1);
    final alert = f.db.collection('alerts').doc('cycle_$bid');
    expect((await alert.get()).data()!['userId'], 'c');
    await alert.update({'read': true});
    expect((await repo.publish(rid)).notified, 0);
    expect((await alert.get()).data()!['read'], true);
  });

  test('a partial payment records the amount and alerts the owner once', () async {
    final f = BillingFixture();
    await f.seed();
    await f.db.collection('generators').doc('g').update({'ownerUid': 'o'});
    final rid = await f.closed(), bid = '${rid}_c', pid = '${bid}_1';
    final repo = DistributionRepository(TenantStore(f.db, () => 'o'));
    await repo.publish(rid);
    Future<void> pay() => f.consumer.submitPayment(
      bid, amount: 5000, date: DateTime.utc(2026,12,17).millisecondsSinceEpoch,
      reference: '00-AB', method: 'jawwalPay',
    );
    await pay();
    await expectLater(pay(), throwsStateError);
    final alerts = await f.db.collection('alerts')
        .where('userId', isEqualTo: 'o').get();
    expect(alerts.docs.map((d) => d.id), ['cycle_payment_$pid']);
    final payment = (await f.db.collection('cyclePayments').doc(pid).get()).data()!;
    expect(payment['amountAgorot'], 5000);
    expect(payment['reference'], '00-AB');
    await f.owner.reviewPayment(pid, true);
    final bill = (await f.db.collection('cycleBills').doc(bid).get()).data()!;
    expect(bill['status'], 'partial');
    expect(bill['amountAgorot'] - bill['paidAgorot'], 23000);
  });

  test(
    'publication resumes without duplicate alerts or resetting read state',
    () async {
      final f = BillingFixture();
      await f.seed();
      final rid = await f.closed(), id = '${rid}_c';
      final repo = DistributionRepository(TenantStore(f.db, () => 'o'));
      final first = await repo.publish(rid);
      expect(first.sent, 1);
      expect(first.notified, 1);
      expect((await f.db.collection('alerts').get()).size, 1);
      await f.db.collection('alerts').doc('cycle_$id').update({'read': true});
      final second = await repo.publish(rid);
      expect(second.skipped, 1);
      expect(
        (await f.db.collection('alerts').doc('cycle_$id').get())
            .data()!['read'],
        true,
      );
      expect((await f.db.collection('billShares').get()).size, 0);
    },
  );
  test(
    'manual invoice linked later gets one notification on resuming publication',
    () async {
      final f = BillingFixture();
      await f.seed();
      final sid = await f.owner.addSubscriber(
        name: 'يدوي',
        phone: '',
        address: '',
        number: '1',
        startingMilli: 0,
      );
      final rid = await f.owner.openRound(DateTime.utc(2026, 11, 15));
      await f.owner.ownerReading(rid, sid, 1000);
      await f.owner.closeRound(rid);
      final repo = DistributionRepository(TenantStore(f.db, () => 'o'));
      expect((await repo.publish(rid)).notified, 0);
      await f.owner.linkAccount(sid, 'c');
      expect((await repo.publish(rid)).notified, 1);
      expect((await repo.publish(rid)).notified, 0);
    },
  );
  test(
    'interrupted issue and publish resume, with progress and linked-only notices',
    () async {
      final f = BillingFixture();
      await f.seed();
      final linked = await f.owner.addSubscriber(
        name: 'مرتبط',
        phone: '',
        address: '',
        number: '001',
        startingMilli: 0,
        userId: 'c',
      );
      final imported = await f.owner.addSubscriber(
        name: 'غير مرتبط',
        phone: '',
        address: '',
        number: '002',
        startingMilli: 0,
      );
      final rid = await f.owner.openRound(DateTime.utc(2026, 11, 15));
      await f.owner.ownerReading(rid, linked, 1000);
      await f.owner.ownerReading(rid, imported, 2000);
      var keepIssuing = true;
      await expectLater(
        f.owner.closeRound(
          rid,
          onProgress: (issued, _) {
            if (issued == 1) keepIssuing = false;
          },
          shouldContinue: () => keepIssuing,
        ),
        throwsStateError,
      );
      expect((await f.db.collection('cycleBills').get()).size, 1);

      final issueProgress = <int>[];
      await f.owner.closeRound(
        rid,
        onProgress: (issued, total) {
          expect(total, 2);
          issueProgress.add(issued);
        },
      );
      expect(issueProgress, [1, 2]);
      expect((await f.db.collection('cycleBills').get()).size, 2);

      final repo = DistributionRepository(TenantStore(f.db, () => 'o'));
      var keepPublishing = true;
      final initial = await repo.publish(
        rid,
        onProgress: (p) {
          if (p.completed == 1) keepPublishing = false;
        },
        shouldContinue: () => keepPublishing,
      );
      expect(initial.completed, 1);

      final publishProgress = <int>[];
      final resumed = await repo.publish(
        rid,
        onProgress: (p) => publishProgress.add(p.completed),
      );
      expect(publishProgress, [1, 2]);
      expect(resumed.unlinked, 1);
      expect(resumed.skipped, 1);
      expect(resumed.failed, 0);
      expect((await f.db.collection('cycleBills').get()).size, 2);
      expect((await f.db.collection('alerts').get()).size, 1);
      expect((await f.db.collection('billShares').get()).size, 0);
    },
  );
}
