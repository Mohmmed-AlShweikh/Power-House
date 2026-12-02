import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/billing_settings/models.dart';
import 'package:generator_portal/features/rounds/models.dart';
import 'package:generator_portal/features/metering/repository.dart';
import 'package:generator_portal/services/tenant_store.dart';

import '../support/billing_fixture.dart';
import 'package:generator_portal/features/subscriber_import/import.dart';

void main() {
  test('UTF-8 import preserves Arabic names and leading zeroes', () {
    final bytes = Uint8List.fromList(utf8.encode(
      '\ufeffname,subscriptionNumber\r\n"ليلى، أحمد",00042\r\n',
    ));
    expect(subscriberRows('csv', bytes), [
      ['name', 'subscriptionNumber'],
      ['ليلى، أحمد', '00042'],
    ]);
  });

  test('consumption and bill total use integer units and agorot', () {
    final reading = calculateBill(
      previousMilli: 100500,
      currentMilli: 107500,
      settings: const BillingSettings(priceAgorot: 200),
    );
    final bill = CycleBill('bill', {
      'amountAgorot': reading.amountAgorot,
      'previousBalanceAgorot': 750,
      'paidAgorot': 300,
    });
    expect(reading.differenceMilli, 7000);
    expect(bill.amount, 1400);
    expect(bill.total, 2150);
    expect(bill.outstanding, 1100);
    expect(bill.status, 'مدفوعة جزئياً');
  });

  test('an imported subscriber is found by both lookups and billed once',
      () async {
    final fixture = BillingFixture();
    await fixture.seed();
    final db = fixture.db;
    await db.collection('generators').doc('g').update({'ownerUid': 'o'});
    await db.collection('users').doc('admin').set({'role': 'super_admin'});
    await db.collection('users').doc('reader').set({
      'role': 'meter_reader',
      'generatorId': 'g',
      'status': 'approved',
    });
    await db.collection('meterStaff').doc('reader').set({
      'generatorId': 'g',
      'active': true,
    });
    final importer = SubscriberImport(TenantStore(db, () => 'admin'));
    const rows = [
      ['name', 'subscriptionNumber'],
      ['ليلى', '0042'],
      ['مكرر', '0042'],
    ];
    final first = await importer.run('g', 'o', rows);
    expect(first.added, 1);
    expect(first.skipped, 1);
    final record = db
        .collection('generators')
        .doc('g')
        .collection('consumers')
        .doc('0042');
    final token = (await record.get()).data()!['qrToken'] as String;
    expect(token, matches(r'^[A-Za-z0-9_-]{22}$'));
    expect((await importer.run('g', 'o', rows)).skipped, 2);
    expect((await record.get()).data()!['qrToken'], token);
    final index = (await db.collection('qrIndex').doc(token).get()).data()!;
    final subscriber = index['subscriberId'] as String;
    await fixture.owner.setStartingReading(subscriber, 5000);
    await fixture.owner.assignReader(subscriber, 'reader');
    final period = DateTime.utc(2026, 11, 15);
    final round = await fixture.owner.openRound(period);
    final repo = MeteringRepository(TenantStore(db, () => 'reader'));
    final row = (await repo.scan(token))!;
    expect(row.id, (await repo.search('0042')).single.id);
    expect(row.id, (await repo.search('ليل')).single.id);
    expect(row.previousMilli, 5000);
    await repo.saveOnce(row, 7000, confirmed: false);
    await expectLater(
        repo.saveOnce(row, 8000, confirmed: false), throwsStateError);
    final reading =
        (await db.collection('meterReadings').doc(row.id).get()).data()!;
    expect(reading['draftBill']['status'], 'draft');
    expect(reading['draftBill']['totalAgorot'], 5600);
    final state =
        (await db.collection('accountBalances').doc(subscriber).get()).data()!;
    expect(state['lastReadingMilli'], 7000);
    await fixture.owner.closeRound(round);
    expect(await repo.balance(subscriber), 5600);
    await expectLater(fixture.owner.openRound(period), throwsStateError);
  });
}
