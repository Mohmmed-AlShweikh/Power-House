import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/billing_settings/models.dart';
import '../../../features/rounds/models.dart';
import '../../../features/rounds/providers.dart';
import '../../../features/rounds/subscription_activation.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/data_provider.dart';
import '../../../providers/tenant_provider.dart';
import '../../../services/firestore_reads.dart';
import '../../../theme/portal_tokens.dart';
import '../../widgets/notification_bell.dart';
import '../../widgets/portal_components.dart';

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

class ConsumerReadingsTab extends ConsumerWidget {
  const ConsumerReadingsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uid = ref.watch(authProvider).user?.uid ?? '';
    final tenant = ref.watch(tenantIdProvider);
    final link = ref.watch(myBillingLinkProvider);
    final linkDoc = link.valueOrNull;
    final data = linkDoc?.id == uid ? linkDoc?.data() : null;
    final id = data?['subscriberId'];
    final scopedId =
        id is String && id.isNotEmpty && data?['generatorId'] == tenant
            ? id
            : null;
    final AsyncValue<QuerySnapshot<Map<String, dynamic>>?> raw =
        scopedId == null
            ? const AsyncData<QuerySnapshot<Map<String, dynamic>>?>(null)
            : ref.watch(_consumerMeterReadings(scopedId));
    // Published cycle snapshots are also the readings history for legacy
    // accounts that can already see their own cycle bills by userId.
    final cycles = ref.watch(publishedCycleBillsProvider);
    final manual = ref.watch(billsProvider(uid));
    final published = <CycleBill>[
      for (final bill in cycles.valueOrNull ?? const <CycleBill>[])
        if (bill.generatorId == tenant &&
            (bill.userId == uid ||
                (scopedId != null && bill.data['subscriberId'] == scopedId)))
          bill,
    ];
    final byId = <String, _Reading>{};
    for (final doc in raw.valueOrNull?.docs ?? []) {
      final fields = doc.data();
      if (fields['generatorId'] != tenant ||
          fields['subscriberId'] != scopedId) {
        continue;
      }
      final reading = _Reading.tryParse(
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
      final revision = bill.data['revision'];
      if (rawReading != null && !(revision is int && revision > 0)) continue;
      final reading = _Reading.tryParse(snapshot, rawReading?.date ?? bill.date);
      if (reading != null) byId[bill.id] = reading;
    }
    final readings = byId.values.toList()
      ..sort(
        (a, b) => (b.date?.millisecondsSinceEpoch ?? 0).compareTo(
          a.date?.millisecondsSinceEpoch ?? 0,
        ),
      );
    final manualUsage = manualBillsWithoutCycleDuplicates(
      (manual.valueOrNull ?? []).where(
        (bill) => bill.userId == uid && bill.generatorId == tenant,
      ),
      published,
    );
    final sources = <AsyncValue<Object?>>[link, raw, cycles, manual];
    final failed = sources.any((source) => source.hasError);
    final loading = sources.any((source) => source.isLoading);
    return PortalPage(
      title: 'القراءات',
      subtitle: 'سجل قراءات عدادك',
      actions: const [NotificationBell()],
      children: [
        if (failed) ...[
          const PortalErrorState('تعذّر تحميل بعض بيانات القراءات'),
          TextButton(
            onPressed: () {
              ref.invalidate(myBillingLinkProvider);
              ref.invalidate(cycleBillsProvider);
              ref.invalidate(billsProvider(uid));
              if (scopedId != null) {
                ref.invalidate(_consumerMeterReadings(scopedId));
              }
            },
            child: const Text('إعادة المحاولة'),
          ),
        ],
        if (readings.isEmpty && manualUsage.isEmpty)
          if (loading)
            const Center(child: CircularProgressIndicator())
          else if (!failed)
            const PortalEmptyState(
              'لا توجد قراءات مسجلة بعد',
              icon: Icons.electric_meter_outlined,
            ),
        for (final reading in readings)
          _ReadingPanel(
            rows: [
              PortalLabelValue(
                label: 'تاريخ القراءة',
                value: _dateLabel(reading.date),
              ),
              PortalLabelValue(
                label: 'القراءة السابقة',
                value: formatFixed(reading.previous, 3),
              ),
              PortalLabelValue(
                label: 'القراءة الحالية',
                value: formatFixed(reading.current, 3),
              ),
              PortalLabelValue(
                label: 'الفرق',
                value: formatFixed(reading.used, 3),
                prominent: true,
              ),
            ],
          ),
        if (manualUsage.isNotEmpty) ...[
          const PortalSection('الاستهلاك من الفواتير اليدوية'),
          const Padding(
            padding: EdgeInsets.only(bottom: PortalTokens.sm),
            child: Text(
              'هذه الفواتير تسجّل الاستهلاك فقط، بدون قراءات للعداد.',
            ),
          ),
          for (final bill in manualUsage)
            _ReadingPanel(
              rows: [
                PortalLabelValue(
                  label: 'تاريخ إصدار الفاتورة',
                  value: _dateLabel(bill.createdAt),
                ),
                PortalLabelValue(
                  label: 'الاستهلاك (${bill.unitName})',
                  value: bill.kwh.toStringAsFixed(3),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

String _dateLabel(DateTime? date) =>
    date?.toIso8601String().split('T').first ?? '—';

class _Reading {
  const _Reading(this.previous, this.current, this.used, this.date);
  final int previous, current, used;
  final DateTime? date;

  static _Reading? tryParse(Map data, DateTime? date) {
    final previous = data['previousMilli'];
    final current = data['currentMilli'];
    if (previous is! int || current is! int) return null;
    final start = data['startingMilli'];
    final base = data['newMeter'] == true && start is int ? start : previous;
    final used = data['differenceMilli'];
    return _Reading(
      previous,
      current,
      used is int ? used : current - base,
      date,
    );
  }
}

class _ReadingPanel extends StatelessWidget {
  const _ReadingPanel({required this.rows});
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: PortalTokens.md),
        child: PortalPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        ),
      );
}
