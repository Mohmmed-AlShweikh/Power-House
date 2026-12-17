import '../billing_settings/models.dart';

class PublishResult {
  final int sent, skipped, failed, notified, unlinked, total;
  final Object? firstError;
  const PublishResult({
    required this.sent,
    required this.skipped,
    required this.failed,
    required this.notified,
    required this.unlinked,
    required this.total,
    this.firstError,
  });

  int get completed => sent + skipped;
}

String cycleAlertRecipient(
  Map<String, dynamic> bill,
  Map<String, dynamic>? subscriber,
) {
  if (subscriber != null &&
      subscriber['generatorId'] == bill['generatorId']) {
    return subscriber['userId'] as String? ?? '';
  }
  return bill['userId'] as String? ?? '';
}

bool cyclePublicationCurrent(Map<String, dynamic> bill, {String? recipient}) =>
    bill['published'] == true &&
    (bill['publicationRecipient'] ?? '') ==
        (recipient ?? bill['userId'] ?? '');

String cycleBillAlertBody(Map<String, dynamic> bill, int totalOutstanding) {
  final snapshot = Map<String, dynamic>.from(bill['snapshot'] as Map);
  final currentDue =
      (bill['amountAgorot'] as int) - (bill['paidAgorot'] as int);
  final previousDue = totalOutstanding > currentDue
      ? totalOutstanding - currentDue
      : 0;
  final total = previousDue + currentDue;
  String amount(int value) => '₪${formatFixed(value, 2)}';
  String reading(String key) =>
      snapshot[key] is int ? formatFixed(snapshot[key] as int, 3) : '—';
  return [
    'القراءة السابقة: ${reading('previousMilli')}',
    'القراءة الحالية: ${reading('currentMilli')}',
    'الفرق: ${reading('differenceMilli')}',
    'المتراكم: ${amount(previousDue)}',
    'مبلغ الفاتورة: ${amount(bill['amountAgorot'] as int)}',
    'إجمالي المبلغ المطلوب: ${amount(total)}',
  ].join('\n');
}
