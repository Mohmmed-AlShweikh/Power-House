import 'generator_model.dart';
import 'payment_model.dart';

enum BillStatus { pending, pendingReview, paid, rejected }

class Bill {
  final String id;
  final String generatorId;
  final String userId;
  final String? roundBillId;
  final String month;
  final int year;
  final int? weekNumber;
  final int amount;
  final double kwh;
  final BillStatus status;
  final DateTime createdAt;
  final Map<String, dynamic>? billingSnapshot;
  String get unitName =>
      (billingSnapshot?['settings'] as Map?)?['unitName'] as String? ?? 'وحدة';
  final PaymentRecord? payment;
  final String reviewReason;
  final String? reviewedBy;
  final int? reviewedAt;

  const Bill({
    required this.id,
    this.generatorId = defaultGeneratorId,
    required this.userId,
    this.roundBillId,
    required this.month,
    required this.year,
    this.weekNumber,
    required this.amount,
    required this.kwh,
    required this.status,
    this.payment,
    this.reviewReason = '',
    this.reviewedBy,
    this.reviewedAt,
    required this.createdAt,
    this.billingSnapshot,
  });

  factory Bill.fromMap(String id, Map<String, dynamic> map) {
    final weekValue = map['weekNumber'];
    return Bill(
      id: id,
      generatorId: normalizedGeneratorId(map['generatorId']),
      userId: map['userId'] ?? '',
      roundBillId: map['roundBillId'] is String ? map['roundBillId'] : null,
      month: map['month'] ?? '',
      year: map['year'] ?? 2024,
      weekNumber: weekValue is int
          ? weekValue
          : (weekValue is num ? weekValue.toInt() : null),
      amount: map['amount'] ?? 0,
      kwh: (map['kwh'] ?? 0).toDouble(),
      status: _parseStatus(map['status']),
      payment: map['payment'] is Map
          ? PaymentRecord.fromMap(Map<String, dynamic>.from(map['payment']))
          : null,
      reviewReason: map['reviewReason'] as String? ?? '',
      reviewedBy: map['reviewedBy'] as String?,
      reviewedAt: map['reviewedAt'] as int?,
      createdAt: _parseDate(map['createdAt']),
      billingSnapshot: map['billingSnapshot'] is Map
          ? Map<String, dynamic>.unmodifiable(map['billingSnapshot'])
          : null,
    );
  }

  Map<String, dynamic> toMap() {
    final data = {
      'generatorId': generatorId,
      'userId': userId,
      if (roundBillId != null) 'roundBillId': roundBillId,
      'month': month,
      'year': year,
      'amount': amount,
      if (billingSnapshot != null) 'billingSnapshot': billingSnapshot,
      if (billingSnapshot != null) 'amountAgorot': amount * 100,
      'kwh': kwh,
      'status': status.name,
      if (payment != null) 'payment': payment!.toMap(),
      if (reviewReason.isNotEmpty) 'reviewReason': reviewReason,
      if (reviewedBy != null) 'reviewedBy': reviewedBy,
      if (reviewedAt != null) 'reviewedAt': reviewedAt,
      'createdAt': createdAt.millisecondsSinceEpoch,
    };
    if (weekNumber != null) {
      data['weekNumber'] = weekNumber;
      data['billingPeriod'] = 'weekly';
    } else {
      data['billingPeriod'] = 'monthly';
    }
    return data;
  }

  static BillStatus _parseStatus(dynamic v) {
    if (v == 'paid') return BillStatus.paid;
    if (v == 'rejected') return BillStatus.rejected;
    if (v == 'pendingReview') return BillStatus.pendingReview;
    return BillStatus.pending;
  }

  static DateTime _parseDate(dynamic v) {
    if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
    return DateTime.now();
  }
}
