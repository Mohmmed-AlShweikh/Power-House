import 'package:flutter_test/flutter_test.dart';
import '../support/billing_fixture.dart';

void main() {
  test(
    'bulk assignment keeps the catalog scoped and keeps completed readings attributed',
    () async {
      final f = BillingFixture();
      await f.seed();
      for (final uid in ['r1', 'r2']) {
        await f.db.collection('meterStaff').doc(uid).set({
          'generatorId': 'g',
          'name': uid,
          'active': true,
        });
      }
      Future<String> add(String number) => f.owner.addSubscriber(
        name: 'مشترك',
        phone: '0591234567',
        address: '',
        number: number,
        startingMilli: 0,
      );
      final first = await add('001'), second = await add('002');
      await f.owner.assignReaderBatch({first, second}, 'r1');
      final rid = await f.owner.openRound(DateTime.utc(2026, 12, 12));
      await f.owner.ownerReading(rid, first, 3500);
      await f.owner.assignReaderBatch({first, second}, 'r2');
      final assignments = f.db.collection('meterAssignments');
      expect(
        (await assignments.doc('${rid}_$first').get()).data()?['readerUid'],
        'r1',
      );
      expect(
        (await assignments.doc('${rid}_$second').get()).data()?['readerUid'],
        'r2',
      );
      for (final id in [first, second]) {
        final view =
            (await f.db.collection('readerSubscriberViews').doc(id).get())
                .data()!;
        expect(view['readerUid'], 'r2');
        expect(view.containsKey('phone'), false);
      }
      await f.db.collection('meterStaff').doc('r1').update({'active': false});
      await expectLater(
        f.owner.assignReaderBatch({first, second}, 'r1'),
        throwsStateError,
      );
    },
  );
}
