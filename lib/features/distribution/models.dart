import '../billing_settings/models.dart';

class PublishResult {
  final int sent, skipped, failed, notified;
  const PublishResult(this.sent, this.skipped, this.failed, this.notified);
}

String billShareText(Map<String, dynamic> b) =>
    'بوابة المولدات\nفاتورة ${DateTime.fromMillisecondsSinceEpoch(b['date'], isUtc: true).toIso8601String().substring(0, 10)}\nالمشترك: ${b['name']}\nالمبلغ: \u2066₪${formatFixed(b['amountAgorot'], 2)}\u2069\nالمدفوع: \u2066₪${formatFixed(b['paidAgorot'], 2)}\u2069\nالمتبقي: \u2066₪${formatFixed(b['amountAgorot'] - b['paidAgorot'], 2)}\u2069\nيرجى مراجعة صاحب المولد عند وجود استفسار.';

String cycleBillAlertBody(Map<String, dynamic> bill, int totalOutstanding) {
  final snapshot = Map<String, dynamic>.from(bill['snapshot'] as Map);
  final currentDue =
      (bill['amountAgorot'] as int) - (bill['paidAgorot'] as int);
  final previousDue =
      totalOutstanding > currentDue ? totalOutstanding - currentDue : 0;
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
