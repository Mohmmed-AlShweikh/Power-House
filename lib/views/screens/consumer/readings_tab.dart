import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/billing_settings/models.dart';
import '../../../theme/portal_tokens.dart';
import '../../widgets/notification_bell.dart';
import '../../widgets/portal_components.dart';
import 'reading_history.dart';

class ConsumerReadingsTab extends ConsumerWidget {
  const ConsumerReadingsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(consumerReadingHistoryProvider);
    final readings = history.readings;
    final manualUsage = history.manual;
    final failed = history.failed;
    final loading = history.loading;
    return PortalPage(
      title: 'القراءات',
      subtitle: 'سجل قراءات عدادك',
      actions: const [NotificationBell()],
      children: [
        if (failed) ...[
          const PortalErrorState('تعذّر تحميل بعض بيانات القراءات'),
          TextButton(
            onPressed: () => refreshConsumerReadingHistory(ref),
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
