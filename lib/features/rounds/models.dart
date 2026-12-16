import '../../models/bill_model.dart';
import '../billing_settings/models.dart';

class CycleBill {
  final String id;
  final Map<String, dynamic> data;
  CycleBill(this.id, this.data);
  String get generatorId => data['generatorId'] as String? ?? '';
  String get userId => data['userId'] as String? ?? '';
  bool get published => data['published'] == true;
  DateTime get date => DateTime.fromMillisecondsSinceEpoch(
    data['date'] as int? ?? 0,
    isUtc: true,
  );
  int get amount => data['amountAgorot'] as int;
  int get paid => data['paidAgorot'] as int? ?? 0;
  int get outstanding => amount - paid;
  String get status => outstanding == 0
      ? 'مدفوعة'
      : paid > 0
      ? 'مدفوعة جزئياً'
      : 'غير مدفوعة';
  Map<String, dynamic> get snapshot =>
      Map<String, dynamic>.from(data['snapshot']);
}

/// Preserve independently issued invoices, even for the same user and period.
/// A legacy mirror is removed only when it identifies a published round bill.
List<Bill> manualBillsWithoutCycleDuplicates(
  Iterable<Bill> manual,
  Iterable<CycleBill> cycles,
) {
  final cycleKeys = {
    for (final b in cycles)
      if (b.published) (b.generatorId, b.id),
  };
  final seen = <(String, String)>{};
  return [
    for (final b in manual)
      if (!cycleKeys.contains((b.generatorId, b.roundBillId ?? b.id)) &&
          seen.add((b.generatorId, b.id)))
        b,
  ];
}

Iterable<CycleBill> distinctCycleBills(Iterable<CycleBill> bills) {
  final seen = <(String, String)>{};
  return bills.where((b) => seen.add((b.generatorId, b.id))).toList();
}

int sumCycleOutstanding(Iterable<CycleBill> bills) =>
    distinctCycleBills(bills).fold(0, (sum, bill) => sum + bill.outstanding);

class BillingSubscriber {
  final String id;
  final Map<String, dynamic> data;
  BillingSubscriber(this.id, this.data);
  String get name => data['name'];
  int get previousMilli => data['previousMilli'] as int;
}

int positiveMoney(String input) {
  final n = parseFixed(input, 2);
  if (n <= 0 || n > 1000000000000) throw const FormatException('مبلغ غير صالح');
  return n;
}
