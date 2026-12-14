import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../models/generator_schedule.dart';
import '../../../providers/data_provider.dart';
import '../../../services/firebase_service.dart';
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
    final priceValue = double.tryParse(price.text.trim().replaceAll(',', '.'));
    if (priceValue == null || !priceValue.isFinite || priceValue <= 0) {
      setState(() => error = 'أدخل سعرًا صالحًا.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final service = ref.read(firebaseServiceProvider);
      if (scheduleTouched && priceValue == widget.generator.pricePerKwh) {
        await service.updateOperatingSchedule(schedule);
      } else {
        await service.updatePricePerKwh(priceValue,
            schedule: scheduleTouched ? schedule : null);
      }
      if (mounted) completePortalSave(context, message: 'تم حفظ التعديلات.');
    } catch (_) {
      if (mounted) {
        setState(
            () => error = 'تعذر الحفظ. تحقق من السعر والاتصال وأعد المحاولة.');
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
          FilledButton(
            onPressed: saving ? null : save,
            child: Text(saving ? 'جارٍ الحفظ…' : 'حفظ التعديلات'),
          ),
        ],
      ),
    );
  }
}
