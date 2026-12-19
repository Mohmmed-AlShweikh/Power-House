import 'package:flutter_test/flutter_test.dart';
import 'package:generator_portal/features/rounds/models.dart';
import 'package:generator_portal/models/bill_model.dart';
import 'package:generator_portal/providers/data_provider.dart';

void main() {
  final december = DateTime.utc(2026, 12);
  Bill manual(String id, BillStatus status, {String? roundBillId}) => Bill(
    id: id,
    userId: 'u',
    generatorId: 'g',
    month: 'ديسمبر',
    year: 2026,
    amount: 100,
    kwh: 0,
    status: status,
    roundBillId: roundBillId,
    createdAt: december,
  );
  CycleBill cycle(
    String id,
    int amount,
    int paid, {
    bool published = true,
    DateTime? date,
    String generator = 'g',
  }) => CycleBill(id, {
    'generatorId': generator,
    'userId': 'u',
    'published': published,
    'date': (date ?? december).millisecondsSinceEpoch,
    'amountAgorot': amount,
    'paidAgorot': paid,
  });

  test(
    'mixed sources count independent invoices and actual partial payments exactly once',
    () {
      final round = cycle('round_u', 3055, 1000);
      final summary = tallyMonthlyBills(
        [
          manual('manual', BillStatus.rejected),
          manual('paid', BillStatus.paid),
          manual('mirror', BillStatus.pending, roundBillId: 'round_u'),
          manual('round_u', BillStatus.pending),
        ],
        [
          round,
          round,
          cycle('paid_round', 1050, 1050),
          cycle('future', 5000, 0, date: DateTime.utc(2027, 1)),
          cycle('draft', 5000, 0, published: false),
        ],
        december,
      );

      expect(summary.unpaidCount, 2);
      expect(summary.paidCount, 2);
      expect(summary.unpaidAgorot, 12055);
      expect(summary.paidAgorot, 12050);
      expect(summary.unpaidDisplay, '120.55');
      expect(summary.paidDisplay, '120.50');
    },
  );

  test(
    'single statement balance adds all invoice residuals without double-counting',
    () {
      final partial = cycle('partial', 1000, 500);
      expect(
        sumCycleOutstanding([partial, partial, cycle('open', 1000, 0)]),
        1500,
      );
    },
  );

  test(
    'cross-tenant ids and unfinished rounds do not silently hide a manual bill',
    () {
      final manualBill = manual('same', BillStatus.pending);
      expect(
        manualBillsWithoutCycleDuplicates(
          [manualBill],
          [
            cycle('same', 1000, 0, generator: 'other'),
            cycle('same', 1000, 0, published: false),
          ],
        ),
        [manualBill],
      );
    },
  );
}
