import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/billing_settings/models.dart';
import '../../../models/generator_schedule.dart';
import '../../../providers/data_provider.dart';
import '../../../services/firebase_service.dart';
import '../../../services/operation_errors.dart';
import '../../../theme/portal_tokens.dart';
import '../../widgets/generator_schedule_panel.dart';
import '../../widgets/portal_keyboard.dart';
import '../../widgets/portal_numeric_field.dart';

void showGeneratorSettings(BuildContext context, WidgetRef ref) {
  final generator =
      settledValue<GeneratorState?>(ref.read(generatorProvider), null);
  if (generator == null) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('انتظر حتى يتم تحميل إعدادات المولّد.')),
    );
    return;
  }
  showPortalFormSheet<void>(
    context: context,
    builder: (_) => _GeneratorSettingsSheet(generator: generator),
  );
}

class _GeneratorSettingsSheet extends ConsumerStatefulWidget {
  const _GeneratorSettingsSheet({required this.generator});

  final GeneratorState generator;

  @override
  ConsumerState<_GeneratorSettingsSheet> createState() =>
      _GeneratorSettingsSheetState();
}

class _GeneratorSettingsSheetState
    extends ConsumerState<_GeneratorSettingsSheet> {
  late final price = TextEditingController(
    text: widget.generator.pricePerKwh.toStringAsFixed(2),
  );
  late GeneratorSchedule schedule =
      widget.generator.schedule ?? const GeneratorSchedule(0);
  bool scheduleTouched = false;
  bool saving = false;
  String? error;

  @override
  void dispose() {
    price.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    final priceText = price.text.trim().replaceAll(',', '.');
    final displayedPrice = widget.generator.pricePerKwh.toStringAsFixed(2);
    final scheduleOnly = scheduleTouched &&
        double.tryParse(priceText) == double.tryParse(displayedPrice);
    int? priceAgorot;
    if (!scheduleOnly) {
      try {
        priceAgorot = parseFixed(priceText, 2);
        if (priceAgorot <= 0 || priceAgorot > 1000000) {
          throw const FormatException();
        }
      } on FormatException {
        setState(() =>
            error = 'أدخل سعرًا من 0.01 إلى 10000 وبحد أقصى منزلتين عشريتين.');
        return;
      }
    }
    FocusScope.of(context).unfocus();
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final service = ref.read(firebaseServiceProvider);
      if (priceAgorot == null) {
        await service.updateOperatingSchedule(schedule);
      } else {
        await service.updatePricePerKwh(priceAgorot / 100,
            schedule: scheduleTouched ? schedule : null);
      }
      if (mounted) completePortalSave(context, message: 'تم حفظ التعديلات.');
    } catch (e) {
      if (mounted) {
        setState(() => error = operationMessage(e));
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: PortalTokens.pagePadding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
                child: Text('السعر وجدول التشغيل',
                    style: theme.textTheme.titleLarge)),
            IconButton(
              onPressed: saving ? null : () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
              tooltip: 'إغلاق',
            ),
          ]),
          PortalNumericField(
            controller: price,
            enabled: !saving,
            selectAllOnFocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'السعر الحالي للوحدة'),
          ),
          const SizedBox(height: PortalTokens.lg),
          Text('ساعات التشغيل اليومية', style: theme.textTheme.titleMedium),
          const Text(
              'حدّد بداية كل ساعة يعمل فيها المولّد. كل خيار مدته ساعة.'),
          const SizedBox(height: PortalTokens.sm),
          Wrap(
            spacing: PortalTokens.sm,
            children: [
              for (var hour = GeneratorSchedule.firstHour;
                  hour < GeneratorSchedule.endHour;
                  hour++)
                FilterChip(
                  label: Text(scheduleHourLabel(hour)),
                  selected: schedule.operatesAt(hour),
                  onSelected: saving
                      ? null
                      : (_) => setState(() {
                            schedule = schedule.toggle(hour);
                            scheduleTouched = true;
                          }),
                ),
            ],
          ),
          Wrap(
            spacing: PortalTokens.sm,
            children: [
              TextButton(
                onPressed: saving
                    ? null
                    : () => setState(() {
                          schedule = const GeneratorSchedule(
                              GeneratorSchedule.maxMask);
                          scheduleTouched = true;
                        }),
                child: const Text('تشغيل كل الساعات'),
              ),
              TextButton(
                onPressed: saving
                    ? null
                    : () => setState(() {
                          schedule = const GeneratorSchedule(0);
                          scheduleTouched = true;
                        }),
                child: const Text('إيقاف كل الساعات'),
              ),
            ],
          ),
          if (error != null)
            Text(error!, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: PortalTokens.sm),
          FilledButton(
            onPressed: saving ? null : save,
            child: saving
                ? const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox.square(
                        dimension: PortalTokens.lg,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: PortalTokens.sm),
                      Text('جارٍ الحفظ…'),
                    ],
                  )
                : const Text('حفظ التعديلات'),
          ),
        ],
      ),
    );
  }
}
