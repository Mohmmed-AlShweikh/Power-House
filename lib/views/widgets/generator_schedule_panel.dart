import 'package:flutter/material.dart';

import '../../models/generator_schedule.dart';
import '../../theme/portal_tokens.dart';
import 'portal_components.dart';

String scheduleHourLabel(int hour) {
  if (hour == 0 || hour == 24) return '12:00 منتصف الليل';
  final clockHour = hour % 12 == 0 ? 12 : hour % 12;
  return '$clockHour:00 ${hour % 24 < 12 ? 'ص' : 'م'}';
}

class GeneratorSchedulePanel extends StatelessWidget {
  const GeneratorSchedulePanel({super.key, this.schedule, this.onEdit});

  final GeneratorSchedule? schedule;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final periods = schedule?.periods;
    return PortalPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.schedule_outlined),
              const SizedBox(width: PortalTokens.sm),
              Expanded(child: Text('جدول التشغيل', style: text.titleLarge)),
              if (onEdit != null)
                TextButton(onPressed: onEdit, child: const Text('تعديل')),
            ],
          ),
          const SizedBox(height: PortalTokens.sm),
          Text(
            'الفترات اليومية من 8 صباحًا حتى 1 صباحًا',
            style: text.bodySmall,
          ),
          const SizedBox(height: PortalTokens.sm),
          if (periods == null)
            const Text('جدول التشغيل غير محدد بعد')
          else
            for (final period in periods) ...[
              const Divider(height: PortalTokens.line),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: PortalTokens.sm),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${scheduleHourLabel(period.start)} – ${scheduleHourLabel(period.end)}',
                        style: text.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: PortalTokens.sm),
                    PortalStatusChip(
                      label: period.operating ? 'تشغيل' : 'توقف',
                      tone: period.operating
                          ? PortalTone.working
                          : PortalTone.stopped,
                      icon: period.operating
                          ? Icons.electric_bolt_outlined
                          : Icons.pause_outlined,
                    ),
                  ],
                ),
              ),
            ],
        ],
      ),
    );
  }
}
