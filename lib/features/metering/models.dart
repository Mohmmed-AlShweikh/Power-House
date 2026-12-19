import '../rounds/subscription_number.dart';

String meterQrPayload(String subscriberId) =>
    'generator-portal:meter:v1:$subscriberId';

MeterAssignment? assignedMeterForQr(
  Iterable<MeterAssignment> assignments,
  String code,
) {
  for (final row in assignments) {
    // Existing assignments combine the round ID and stable subscriber ID.
    final prefix = '${row.roundId}_';
    if (row.id.startsWith(prefix) &&
        meterQrPayload(row.id.substring(prefix.length)) == code) {
      return row;
    }
  }
  return null;
}

class MeterAssignment {
  final String id, generatorId, readerUid, roundId, name, address, number;
  final int previousMilli, averageMilli;
  final int? outstandingAgorot;
  const MeterAssignment({
    required this.id,
    required this.generatorId,
    required this.readerUid,
    required this.roundId,
    required this.name,
    required this.address,
    required this.number,
    required this.previousMilli,
    this.averageMilli = 0,
    this.outstandingAgorot,
  });
  factory MeterAssignment.fromMap(String id, Map<String, dynamic> d) =>
      MeterAssignment(
        id: id,
        generatorId: d['generatorId'],
        readerUid: d['readerUid'],
        roundId: d['roundId'],
        name: d['name'],
        address: d['address'],
        number: d['number'],
        previousMilli: d['previousMilli'],
        averageMilli: d['averageMilli'] ?? 0,
        outstandingAgorot: d['outstandingAgorot'] as int?,
      );
  Map<String, dynamic> toMap() => {
    'generatorId': generatorId,
    'readerUid': readerUid,
    'roundId': roundId,
    'name': name,
    'address': address,
    'number': number,
    'previousMilli': previousMilli,
    'averageMilli': averageMilli,
    if (outstandingAgorot != null) 'outstandingAgorot': outstandingAgorot,
  };
  bool abnormal(int current) =>
      averageMilli > 0 && current - previousMilli > averageMilli * 3;
}

class MeterReading {
  final String id;
  final Map<String, dynamic> data;
  final bool pending;
  MeterReading(this.id, this.data, {this.pending = false});
  int get currentMilli => data['currentMilli'] as int;
}

/// Deliberately omit money, addresses, telephone numbers and linked account IDs.
Map<String, dynamic> readerSubscriberView(Map<String, dynamic> data) => {
  'generatorId': data['generatorId'],
  'readerUid': data['readerUid'],
  'name': data['name'],
  // All activation codes are private once claimed, including short numeric
  // subscriptions. Firestore rejects worker projections that expose them.
  'number': (data['activationKey'] as String? ?? '').isNotEmpty
      ? ''
      : readerSafeSubscriptionNumber(data['number'] as String),
  'previousMilli': data['previousMilli'],
};

class ReaderSubscriber {
  final String name, number;
  final int previousMilli;
  const ReaderSubscriber(this.name, this.number, this.previousMilli);

  factory ReaderSubscriber.fromMap(Map<String, dynamic> data) =>
      ReaderSubscriber(
        data['name'] as String,
        data['number'] as String,
        data['previousMilli'] as int,
      );

  bool matches(String term) =>
      name.toLowerCase().contains(term) || number.toLowerCase().contains(term);
}
