import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../features/billing_settings/models.dart';
import '../../../features/billing_shared/widgets.dart';
import '../../../features/rounds/providers.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/tenant_provider.dart';
import '../../../services/firestore_reads.dart';
import '../../../theme/portal_tokens.dart';
import '../../widgets/portal_components.dart';
import '../../widgets/notification_bell.dart';

final _billingLinkProvider = StreamProvider.autoDispose((ref) {
  final uid = ref.watch(authProvider.select((a) => a.user?.uid));
  if (uid == null || !firestoreReady(ref, operational: true)) {
    return Stream<DocumentSnapshot<Map<String, dynamic>>?>.value(null);
  }
  return ref
      .watch(firestoreProvider)
      .collection('billingLinks')
      .doc(uid)
      .autoSnapshots(ref);
});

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
    final link = ref.watch(_billingLinkProvider);
    final tenant = ref.watch(tenantIdProvider);
    return PortalPage(
      title: 'القراءات',
      subtitle: 'سجل قراءات عدادك',
      actions: const [NotificationBell()],
      children: [
        FeatureData(
          value: link,
          retry: () => ref.invalidate(_billingLinkProvider),
          builder: (doc) {
            final data = doc?.data();
            final id = data?['subscriberId'] as String?;
            if (id == null || id.isEmpty || data?['generatorId'] != tenant) {
              return const PortalEmptyState(
                'لا توجد قراءات مرتبطة بحسابك بعد',
                icon: Icons.electric_meter_outlined,
              );
            }
            return _ReadingList(id);
          },
        ),
      ],
    );
  }
}

class _ReadingList extends ConsumerWidget {
  const _ReadingList(this.subscriberId);
  final String subscriberId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final readings = ref.watch(_consumerMeterReadings(subscriberId));
    final corrected = ref.watch(publishedCycleBillsProvider).valueOrNull ?? [];
    return FeatureData(
      value: readings,
      retry: () => ref.invalidate(_consumerMeterReadings(subscriberId)),
      builder: (snapshot) {
        final correctedById = {for (final b in corrected) b.id: b};
        final rows =
            snapshot.docs.map((d) {
              final raw = d.data();
              final bill = correctedById[d.id];
              final reading = bill?.snapshot ?? raw;
              final date =
                  bill?.date.toLocal() ??
                  (raw['updatedAt'] as Timestamp?)?.toDate();
              final previous = (reading['previousMilli'] as int?) ?? 0;
              final current = (reading['currentMilli'] as int?) ?? 0;
              final base = (raw['newMeter'] == true)
                  ? (raw['startingMilli'] as int? ?? previous)
                  : previous;
              return (
                previous: previous,
                current: current,
                used: reading['differenceMilli'] as int? ?? current - base,
                date: date,
              );
            }).toList()..sort(
              (a, b) => (b.date?.millisecondsSinceEpoch ?? 0).compareTo(
                a.date?.millisecondsSinceEpoch ?? 0,
              ),
            );
        if (rows.isEmpty) {
          return const PortalEmptyState(
            'لا توجد قراءات مسجلة بعد',
            icon: Icons.electric_meter_outlined,
          );
        }
        return Column(
          children: [
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: PortalTokens.md),
                child: PortalPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      PortalLabelValue(
                        label: 'تاريخ القراءة',
                        value:
                            row.date?.toIso8601String().split('T').first ?? '—',
                      ),
                      const SizedBox(height: PortalTokens.sm),
                      PortalLabelValue(
                        label: 'القراءة السابقة',
                        value: formatFixed(row.previous, 3),
                      ),
                      PortalLabelValue(
                        label: 'القراءة الحالية',
                        value: formatFixed(row.current, 3),
                      ),
                      PortalLabelValue(
                        label: 'الفرق',
                        value: formatFixed(row.used, 3),
                        prominent: true,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
