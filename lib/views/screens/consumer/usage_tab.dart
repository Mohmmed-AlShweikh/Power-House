import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/billing_settings/models.dart';
import '../../../features/billing_settings/providers.dart';
import '../../../theme/portal_tokens.dart';
import '../../widgets/notification_bell.dart';
import '../../widgets/portal_chart.dart';
import '../../widgets/portal_components.dart';
import '../../widgets/portal_number.dart';
import 'reading_history.dart';

enum _Period { daily, weekly, monthly }

class UsageTab extends ConsumerStatefulWidget {
  const UsageTab({super.key});

  @override
  ConsumerState<UsageTab> createState() => _UsageTabState();
}

class _UsageTabState extends ConsumerState<UsageTab> {
  _Period _period = _Period.monthly;

  @override
  Widget build(BuildContext context) {
    final history = ref.watch(consumerReadingHistoryProvider);
    final defaultUnit = history.readings.isEmpty
        ? 'وحدة'
        : ref.watch(billingSettingsProvider).valueOrNull?.unitName ?? 'وحدة';
    final entries = <(DateTime?, String, int)>[
      for (final reading in history.readings)
        if (reading.used >= 0)
          (reading.date, reading.unitName ?? defaultUnit, reading.used),
      for (final bill in history.manual)
        if (bill.kwh.isFinite && bill.kwh >= 0)
          (bill.createdAt, bill.unitName, (bill.kwh * 1000).round()),
    ];
    final today = DateUtils.dateOnly(DateTime.now());
    final cutoff = switch (_period) {
      _Period.daily => DateTime(today.year, today.month, today.day - 6),
      _Period.weekly => DateTime(today.year, today.month, today.day - 27),
      _Period.monthly => null,
    };
    final byUnit = <String, Map<DateTime?, int>>{};
    for (final (rawDate, unit, used) in entries) {
      final date =
          rawDate == null ? null : DateUtils.dateOnly(rawDate.toLocal());
      if (cutoff != null &&
          (date == null || date.isBefore(cutoff) || date.isAfter(today))) {
        continue;
      }
      final key = date == null
          ? null
          : switch (_period) {
              _Period.daily => date,
              _Period.weekly =>
                DateTime(date.year, date.month, date.day - (date.weekday - 1)),
              _Period.monthly => DateTime(date.year, date.month),
            };
      byUnit
          .putIfAbsent(unit, () => <DateTime?, int>{})
          .update(key, (sum) => sum + used, ifAbsent: () => used);
    }

    return PortalPage(
      title: 'الاستهلاك',
      subtitle: 'بيانات الاستهلاك',
      actions: const [NotificationBell()],
      children: [
        if (history.failed) ...[
          const PortalErrorState('تعذّر تحميل بعض بيانات الاستهلاك'),
          TextButton(
            onPressed: () => refreshConsumerReadingHistory(ref),
            child: const Text('إعادة المحاولة'),
          ),
        ],
        if (entries.isEmpty)
          if (history.loading)
            const Center(child: CircularProgressIndicator())
          else if (!history.failed)
            const PortalEmptyState(
              'لا توجد بيانات استهلاك بعد',
              icon: Icons.bolt,
            ),
        if (entries.isNotEmpty) ...[
          const PortalSection('الفترة'),
          Wrap(
            spacing: PortalTokens.sm,
            children: [
              for (final (period, label) in const [
                (_Period.daily, 'يومي'),
                (_Period.weekly, 'أسبوعي'),
                (_Period.monthly, 'شهري'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: _period == period,
                  onSelected: (_) => setState(() => _period = period),
                ),
            ],
          ),
          const SizedBox(height: PortalTokens.md),
          Text(
            switch (_period) {
              _Period.daily => 'آخر ٧ أيام حسب تاريخ التسجيل',
              _Period.weekly => 'آخر ٢٨ يومًا حسب أسبوع التسجيل',
              _Period.monthly => 'حسب شهر التسجيل',
            },
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const Text(
            'فرق القراءة يُحسب كاملًا في تاريخ تسجيله. '
            'الفواتير اليدوية تظهر بتاريخ إصدارها.',
          ),
          const SizedBox(height: PortalTokens.md),
          if (byUnit.isEmpty)
            const PortalEmptyState(
              'لا يوجد استهلاك مسجّل في هذه الفترة',
              icon: Icons.bolt,
            ),
          for (final entry in byUnit.entries)
            _UsageChart(unit: entry.key, values: entry.value, period: _period),
        ],
      ],
    );
  }
}

class _UsageChart extends StatelessWidget {
  const _UsageChart({
    required this.unit,
    required this.values,
    required this.period,
  });

  final String unit;
  final Map<DateTime?, int> values;
  final _Period period;

  @override
  Widget build(BuildContext context) {
    final dates = values.keys.toList()
      ..sort((a, b) =>
          a == null ? (b == null ? 0 : 1) : (b == null ? -1 : a.compareTo(b)));
    final total = values.values.fold(0, (sum, used) => sum + used);
    final maximum = values.values.fold(0, math.max) / 1000;
    final points = [
      for (final date in dates)
        PortalChartPoint(
          date == null
              ? 'بدون تاريخ'
              : period == _Period.monthly
                  ? '${date.year}/${date.month}'
                  : '${date.day}/${date.month}',
          values[date]! / 1000,
        ),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: PortalTokens.md),
      child: PortalPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('الاستهلاك الكلي'),
            PortalNumber(
              '${formatFixed(total, 3)} $unit',
              style: Theme.of(context).textTheme.displaySmall,
            ),
            const SizedBox(height: PortalTokens.md),
            PortalDataRow(
              label: 'متوسط الفترات المسجّلة',
              value:
                  '${(total / (values.length * 1000)).toStringAsFixed(3)} $unit',
              icon: Icons.analytics_outlined,
            ),
            PortalDataRow(
              label: 'أعلى فترة مسجّلة',
              value: '${maximum.toStringAsFixed(3)} $unit',
              icon: Icons.trending_up,
            ),
            const SizedBox(height: PortalTokens.md),
            ConsumerUsageLineChart(
              points: points,
              maximum: maximum,
            ),
          ],
        ),
      ),
    );
  }
}

/// Points represent recorded totals only. Straight segments do not fill gaps
/// with extra dates or estimated daily readings.
class ConsumerUsageLineChart extends StatelessWidget {
  const ConsumerUsageLineChart({
    super.key,
    required this.points,
    required this.maximum,
  });

  final List<PortalChartPoint> points;
  final double maximum;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      label: 'رسم خطّي للاستهلاك المسجّل',
      child: LayoutBuilder(
        builder: (context, constraints) {
          const plotHeight = 140.0;
          final width = math.max(constraints.maxWidth, points.length * 76.0);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: width,
              child: Column(
                children: [
                  SizedBox(
                    height: plotHeight,
                    width: width,
                    child: CustomPaint(
                      painter: _UsageLinePainter(
                        points: points,
                        maximum: maximum,
                        color: theme.colorScheme.primary,
                        grid: theme.colorScheme.outlineVariant,
                      ),
                    ),
                  ),
                  const SizedBox(height: PortalTokens.sm),
                  Row(
                    textDirection: TextDirection.ltr,
                    children: [
                      for (final point in points)
                        Expanded(
                          child: Column(
                            children: [
                              Text(point.label,
                                  style: theme.textTheme.labelSmall),
                              PortalNumber(
                                point.value.toStringAsFixed(3),
                                style: theme.textTheme.labelSmall,
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _UsageLinePainter extends CustomPainter {
  const _UsageLinePainter({
    required this.points,
    required this.maximum,
    required this.color,
    required this.grid,
  });

  final List<PortalChartPoint> points;
  final double maximum;
  final Color color, grid;

  @override
  void paint(Canvas canvas, Size size) {
    const padding = 8.0;
    final height = size.height - 2 * padding;
    final rule = Paint()..color = grid;
    for (var i = 0; i <= 2; i++) {
      final y = padding + height * i / 2;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), rule);
    }
    if (points.isEmpty) return;
    final scale = maximum > 0 ? maximum : 1.0;
    final step = size.width / points.length;
    final offsets = [
      for (var i = 0; i < points.length; i++)
        Offset(
            step * (i + .5), padding + height * (1 - points[i].value / scale)),
    ];
    final path = Path()..moveTo(offsets.first.dx, offsets.first.dy);
    for (final point in offsets.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );
    final dot = Paint()..color = color;
    for (final point in offsets) {
      canvas.drawCircle(point, 4, dot);
    }
  }

  @override
  bool shouldRepaint(_UsageLinePainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.maximum != maximum ||
      oldDelegate.color != color ||
      oldDelegate.grid != grid;
}
