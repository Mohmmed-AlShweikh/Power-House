import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:generator_portal/features/metering/reading_outbox.dart';
import 'package:generator_portal/features/metering/repository.dart';
import 'package:generator_portal/features/distribution/repository.dart';
import 'package:generator_portal/services/tenant_store.dart';

import 'package:excel/excel.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/metering/models.dart';
import 'package:generator_portal/features/rounds/subscriber_files.dart';
import '../support/billing_fixture.dart';

Uint8List workbook(List<List<String>> rows) {
  final excel = Excel.createExcel();
  final sheet = excel[excel.getDefaultSheet()!];
  for (final row in [subscriberHeaders, ...rows]) {
    sheet.appendRow(row.map(TextCellValue.new).toList());
  }
  return Uint8List.fromList(excel.encode()!);
}

class DelayedReadingRepository extends MeteringRepository {
  DelayedReadingRepository(super.store);
  final acknowledgement = Completer<void>();

  @override
  Future<void> saveAssigned(MeterAssignment row, int current,
          {required bool confirmed}) =>
      acknowledgement.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('XLSX imports 1000 subscribers and keeps leading zeros', () {
    final parsed = readSubscriberWorkbook(workbook([
      for (var i = 0; i < 1000; i++)
        ['مشترك $i', i.toString().padLeft(4, '0'), '0591234567', '12.125'],
    ]));
    expect(parsed, hasLength(1000));
    expect(parsed.first.number, '0000');
    expect(parsed.first.phone, '0591234567');
    expect(parsed.first.previousMilli, 12125);
  });

  test('XLSX marks duplicate and invalid rows before any save', () {
    expect(
        () => readSubscriberWorkbook(workbook([
              ['الأول', '001', '0591234567', '12'],
              ['الثاني', '001', '0591234567', '12'],
              ['الثالث', '003', '0591234567', '-1'],
            ])),
        throwsA(isA<FormatException>().having((e) => e.message, 'صفوف الملف',
            allOf(contains('3'), contains('4')))));
  });

  test('PDF produces 32 compact A4 pages for 1000 stable QR labels', () async {
    final font =
        await rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf');
    final bytes = await buildMeterLabels([
      for (var i = 0; i < 1000; i++)
        MeterLabel('subscriber-$i', 'اسم مشترك $i'),
    ], font);
    final pdf = String.fromCharCodes(bytes);
    expect(pdf, startsWith('%PDF-'));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf), hasLength(32));
  });

  test('PDF fits long Arabic names and starts a new page after 32 labels',
      () async {
    final font =
        await rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf');
    final bytes = await buildMeterLabels([
      for (var i = 0; i < 33; i++)
        MeterLabel(
          'field-meter-$i',
          'محمد إبراهيم عبد الرحمن عبد الله صبحي إسماعيل محمود عبد الكريم',
        ),
    ], font);
    final pdf = String.fromCharCodes(bytes);
    expect(pdf, startsWith('%PDF-'));
    expect(RegExp(r'/Type\s*/Page\b').allMatches(pdf), hasLength(2));
  });

  test(
      'bulk import is repeat-safe and copies only the total into the assignment',
      () async {
    final fixture = BillingFixture();
    await fixture.seed();
    Future<String> import() => fixture.owner.addSubscriber(
          name: 'مشترك',
          phone: '0591234567',
          address: '',
          number: '001',
          startingMilli: 12000,
          bulkImport: true,
        );
    final id = await import();
    await expectLater(import(), throwsStateError);
    expect((await fixture.owner.subscriberImportState()).numbers, {'001'});
    final subscriber = await fixture.owner.doc('billingSubscribers', id).get();
    expect(subscriber.data()!['qrCode'], meterQrPayload(id));
    await fixture.owner.doc('accountBalances', id).update({
      'billedAgorot': 15000,
      'collectedAgorot': 10000,
    });
    final round = await fixture.owner.openRound(DateTime.utc(2026, 12, 1));
    final assignment =
        await fixture.owner.doc('meterAssignments', '${round}_$id').get();
    expect(assignment.data()!['outstandingAgorot'], 5000);
    expect(assignment.data()!.containsKey('collectedAgorot'), isFalse);
  });
  test('QR opens only the assigned subscriber across rounds', () {
    MeterAssignment assignment(String round) => MeterAssignment(
          id: '${round}_subscriber-1',
          roundId: round,
          generatorId: 'g',
          readerUid: 'r',
          name: 'مشترك',
          address: '',
          number: '001',
          previousMilli: 10000,
        );
    final code = meterQrPayload('subscriber-1');
    expect(
        assignedMeterForQr([assignment('round-1')], code)?.roundId, 'round-1');
    expect(
        assignedMeterForQr([assignment('round-2')], code)?.roundId, 'round-2');
    expect(
        assignedMeterForQr(
            [assignment('round-2')], meterQrPayload('not-assigned')),
        isNull);
  });

  test(
      'outbox retains the local reading across restart and clears on server acknowledgement',
      () async {
    SharedPreferences.setMockInitialValues({});
    final fixture = BillingFixture();
    final repository =
        DelayedReadingRepository(TenantStore(fixture.db, () => 'r'));
    const row = MeterAssignment(
      id: 'round_subscriber',
      generatorId: 'g',
      readerUid: 'r',
      roundId: 'round',
      name: 'المشترك',
      address: '',
      number: '001',
      previousMilli: 12000,
    );
    final first = ReadingOutbox(repository, 'r', 'g');
    await first.submit(row, 13000, confirmed: false);
    expect(first.pendingCount, 1);
    first.dispose();

    final other = ReadingOutbox(repository, 'other', 'g');
    final restarted = ReadingOutbox(repository, 'r', 'g');
    addTearDown(other.dispose);
    addTearDown(restarted.dispose);
    await Future<void>.delayed(Duration.zero);
    expect(other.saved, isEmpty);
    expect(restarted.saved[row.id]?.current, 13000);
    await fixture.db.collection('meterReadings').doc(row.id).set({
      'currentMilli': 13000,
      'updatedBy': 'r',
    });
    repository.acknowledgement.complete();
    await Future<void>.delayed(Duration.zero);
    expect(restarted.saved, isEmpty);
  });

  test('one owner readiness alert and one detailed bill alert despite retries',
      () async {
    final fixture = BillingFixture();
    await fixture.seed();
    await fixture.owner.addSubscriber(
      name: 'مشترك',
      phone: '',
      address: '',
      number: '001',
      startingMilli: 20000,
      userId: 'c',
    );
    await fixture.owner
        .doc('accountBalances', 'c')
        .update({'billedAgorot': 5000});
    final round = await fixture.owner.openRound(DateTime.utc(2026, 12, 1));
    await expectLater(fixture.owner.closeRound(round), throwsStateError);
    await fixture.owner.notifyRoundReady(round);
    expect(
        (await fixture.owner.doc('alerts', 'round_ready_$round').get()).exists,
        isFalse);
    await fixture.owner.ownerReading(round, 'c', 30000);
    await fixture.owner.notifyRoundReady(round);
    final readyRef = fixture.owner.doc('alerts', 'round_ready_$round');
    await readyRef.update({'read': true});
    await fixture.owner.notifyRoundReady(round);
    expect((await readyRef.get()).data()!['read'], isTrue);

    await fixture.owner.closeRound(round);
    final distribution =
        DistributionRepository(TenantStore(fixture.db, () => 'o'));
    expect((await distribution.publish(round)).notified, 1);
    final billRef = fixture.owner.doc('alerts', 'cycle_${round}_c');
    final body = (await billRef.get()).data()!['body'] as String;
    expect(
        body,
        allOf(
            contains('القراءة السابقة'),
            contains('القراءة الحالية'),
            contains('الفرق'),
            contains('المتراكم: ₪50.00'),
            contains('إجمالي المبلغ المطلوب')));
    await billRef.update({'read': true});
    expect((await distribution.publish(round)).skipped, 1);
    expect((await billRef.get()).data()!['read'], isTrue);
  });
}
