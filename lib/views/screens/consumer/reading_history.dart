import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/rounds/models.dart';
import '../../../features/rounds/providers.dart';
import '../../../features/rounds/subscription_activation.dart';
import '../../../models/bill_model.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/data_provider.dart';
import '../../../providers/tenant_provider.dart';
import '../../../services/firestore_reads.dart';

final _consumerMeterReadings = StreamProvider.autoDispose.family((
  ref,
  String subscriberId,
) {
  return ref
      .watch(firestoreProvider)
      .collection('meterReadings')
      .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
      .where('subscriberId', isEqualTo: subscriberId)
      .autoSnapshots(ref);
});

final consumerReadingHistoryProvider =
    Provider.autoDispose<ConsumerReadingHistory>((ref) {
  final uid = ref.watch(authProvider).user?.uid ?? '';
  final tenant = ref.watch(tenantIdProvider);
  final link = ref.watch(myBillingLinkProvider);
  final linkDoc = link.valueOrNull;
  final data = linkDoc?.id == uid ? linkDoc?.data() : null;
  final id = data?['subscriberId'];
  final scopedId = uid.isNotEmpty &&
          tenant.isNotEmpty &&
          id is String &&
          id.isNotEmpty &&
          data?['generatorId'] == tenant
      ? id
      : null;
  final AsyncValue<QuerySnapshot<Map<String, dynamic>>?> raw = scopedId == null
      ? const AsyncData<QuerySnapshot<Map<String, dynamic>>?>(null)
      : ref.watch(_consumerMeterReadings(scopedId));
  // Published cycle snapshots are also the readings history for legacy
  // accounts that can already see their own cycle bills by userId.
  final cycles = ref.watch(publishedCycleBillsProvider);
  final manual = ref.watch(billsProvider(uid));
  final published = <CycleBill>[
    for (final bill in cycles.valueOrNull ?? const <CycleBill>[])
      if (uid.isNotEmpty &&
          tenant.isNotEmpty &&
          bill.published &&
          bill.generatorId == tenant &&
          (bill.userId == uid ||
              (scopedId != null && bill.data['subscriberId'] == scopedId)))
        bill,
  ];
  final byId = <String, ConsumerMeterReading>{};
  for (final doc in raw.valueOrNull?.docs ?? []) {
    final fields = doc.data();
    if (fields['generatorId'] != tenant || fields['subscriberId'] != scopedId) {
      continue;
    }
    final reading = ConsumerMeterReading.tryParse(
      fields,
      switch (fields['updatedAt']) {
        final Timestamp timestamp => timestamp.toDate(),
        final int epoch => DateTime.fromMillisecondsSinceEpoch(epoch),
        _ => null,
      },
    );
    if (reading != null) byId[doc.id] = reading;
  }
  // Retain the actual reading date when a bill is issued later. A published
  // correction can replace values, but only after the owner sends it.
  for (final bill in published) {
    final snapshot = bill.data['snapshot'];
    if (snapshot is! Map) continue;
    final rawReading = byId[bill.id];
    final dated = rawReading?.date ??
        (bill.date.millisecondsSinceEpoch > 0 ? bill.date.toLocal() : null);
    final revision = bill.data['revision'];
    final reading = ConsumerMeterReading.tryParse(snapshot, dated);
    if (reading == null) continue;
    if (rawReading != null && !(revision is int && revision > 0)) {
      byId[bill.id] = ConsumerMeterReading(
          rawReading.previous,
          rawReading.current,
          rawReading.used,
          rawReading.date,
          reading.unitName);
    } else {
      byId[bill.id] = reading;
    }
  }
  final readings = byId.values.toList()
    ..sort(
      (a, b) => (b.date?.millisecondsSinceEpoch ?? 0).compareTo(
        a.date?.millisecondsSinceEpoch ?? 0,
      ),
    );
  final manualUsage = manualBillsWithoutCycleDuplicates(
    (manual.valueOrNull ?? []).where(
      (bill) =>
          uid.isNotEmpty &&
          tenant.isNotEmpty &&
          bill.userId == uid &&
          bill.generatorId == tenant &&
          !byId.containsKey(bill.roundBillId ?? bill.id),
    ),
    published,
  );
  final sources = <AsyncValue<Object?>>[link, raw, cycles, manual];
  final failed = sources.any((source) => source.hasError);
  final loading = sources.any((source) => source.isLoading);
  return ConsumerReadingHistory(readings, manualUsage, failed, loading);
});

/// Both tabs use the same scoped, deduplicated measurement history.
class ConsumerReadingHistory {
  const ConsumerReadingHistory(
      this.readings, this.manual, this.failed, this.loading);

  final List<ConsumerMeterReading> readings;
  final List<Bill> manual;
  final bool failed, loading;
}

void refreshConsumerReadingHistory(WidgetRef ref) {
  final uid = ref.read(authProvider).user?.uid ?? '';
  ref.invalidate(myBillingLinkProvider);
  ref.invalidate(cycleBillsProvider);
  ref.invalidate(billsProvider(uid));
  ref.invalidate(_consumerMeterReadings);
}

class ConsumerMeterReading {
  const ConsumerMeterReading(
      this.previous, this.current, this.used, this.date, this.unitName);
  final int previous, current, used;
  final DateTime? date;
  final String? unitName;

  static ConsumerMeterReading? tryParse(Map data, DateTime? date) {
    final previous = data['previousMilli'];
    final current = data['currentMilli'];
    if (previous is! int || current is! int) return null;
    final start = data['startingMilli'];
    final base = data['newMeter'] == true && start is int ? start : previous;
    final used = data['differenceMilli'];
    final settings = data['settings'];
    final unit = settings is Map ? settings['unitName'] : null;
    return ConsumerMeterReading(
      previous,
      current,
      used is int ? used : current - base,
      date,
      unit is String && unit.trim().isNotEmpty ? unit : null,
    );
  }
}
