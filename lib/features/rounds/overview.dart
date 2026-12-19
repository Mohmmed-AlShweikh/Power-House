import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:pdf/pdf.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../theme/portal_tokens.dart';
import '../../views/widgets/portal_components.dart';
import '../billing_settings/models.dart';
import '../billing_shared/widgets.dart';
import 'providers.dart';
import 'label_file_writer_stub.dart'
    if (dart.library.io) 'label_file_writer_io.dart';
import 'subscriber_files.dart';
import 'subscriber_import_screen.dart';

enum _LabelExportAction { save, print, share }

class RoundsOverview extends ConsumerStatefulWidget {
  const RoundsOverview({super.key});

  @override
  ConsumerState<RoundsOverview> createState() => _RoundsOverviewState();
}

class _RoundsOverviewState extends ConsumerState<RoundsOverview> {
  bool exportingLabels = false;

  Future<void> exportLabels(List<MeterLabel> labels) async {
    if (exportingLabels) return;
    setState(() => exportingLabels = true);
    var stage = 'إنشاء ملف الملصقات';
    const filename = 'meter-labels.pdf';

    void report(String message) => ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));

    try {
      labels.sort((a, b) => a.name.compareTo(b.name));
      final font = await rootBundle.load(
        'assets/fonts/NotoSansArabic-Regular.ttf',
      );
      final bytes = await compute(generateMeterLabels, (
        labels: labels,
        font: font,
      ));
      if (!mounted) return;

      stage = 'فتح خيارات التصدير';
      final action = await showModalBottomSheet<_LabelExportAction>(
        context: context,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.save_alt),
                title: const Text('حفظ PDF'),
                onTap: () =>
                    Navigator.pop(sheetContext, _LabelExportAction.save),
              ),
              ListTile(
                leading: const Icon(Icons.print_outlined),
                title: const Text('طباعة الملصقات'),
                onTap: () =>
                    Navigator.pop(sheetContext, _LabelExportAction.print),
              ),
              if (!kIsWeb)
                ListTile(
                  leading: const Icon(Icons.share_outlined),
                  title: const Text('مشاركة PDF'),
                  onTap: () =>
                      Navigator.pop(sheetContext, _LabelExportAction.share),
                ),
            ],
          ),
        ),
      );
      if (!mounted || action == null) return;

      switch (action) {
        case _LabelExportAction.save:
          stage = 'حفظ ملف الملصقات';
          if (kIsWeb) {
            final started = await Printing.sharePdf(
              bytes: bytes,
              filename: filename,
            );
            if (!mounted) return;
            report(started ? 'بدأ تنزيل ملف الملصقات' : 'تعذر بدء تنزيل الملف');
            break;
          }

          final pickerWritesBytes =
              defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS;
          final path = await FilePicker.platform.saveFile(
            fileName: filename,
            type: FileType.custom,
            allowedExtensions: ['pdf'],
            bytes: pickerWritesBytes ? bytes : null,
          );
          if (path != null && !pickerWritesBytes) {
            await writeLabelFile(path, bytes);
          }
          if (!mounted) return;
          report(
            path == null ? 'أُلغي حفظ ملف الملصقات' : 'تم حفظ ملف الملصقات',
          );
          break;
        case _LabelExportAction.print:
          stage = 'طباعة الملصقات';
          final printed = await Printing.layoutPdf(
            name: filename,
            format: PdfPageFormat.a4,
            dynamicLayout: false,
            onLayout: (_) async => bytes,
          );
          if (mounted) {
            report(printed ? 'أُرسل ملف الملصقات للطباعة' : 'لم تكتمل الطباعة');
          }
          break;
        case _LabelExportAction.share:
          stage = 'فتح مشاركة ملف الملصقات';
          final opened = await Printing.sharePdf(
            bytes: bytes,
            filename: filename,
          );
          if (mounted) {
            report(
              opened ? 'فُتحت خيارات المشاركة' : 'لم تفتح خيارات المشاركة',
            );
          }
          break;
      }
    } catch (error) {
      if (!mounted) return;
      final detail = error is PlatformException
          ? error.code == 'permission-denied'
                ? 'الوصول إلى المجلد غير مسموح'
                : error.message ?? error.code
          : error is MissingPluginException || error is UnsupportedError
          ? 'هذه العملية غير متوفرة على الجهاز'
          : error.toString();
      report('تعذر $stage: $detail');
    } finally {
      if (mounted) setState(() => exportingLabels = false);
    }
  }

  Future<void> add(BuildContext context, WidgetRef ref) async {
    final v = await featureForm(
      context,
      'إضافة مشترك يدوي',
      {
        'الاسم': '',
        'هاتف التواصل': '',
        'الحي / العنوان': '',
        'رقم الاشتراك': '',
        'قراءة البداية': '0',
      },
      numeric: {'قراءة البداية', 'هاتف التواصل', 'رقم الاشتراك'},
      optional: {'هاتف التواصل', 'الحي / العنوان'},
    );
    if (v != null && context.mounted) {
      await featureAction(context, () async {
        await ref
            .read(roundsRepositoryProvider)
            .addSubscriber(
              name: v['الاسم']!,
              phone: v['هاتف التواصل']!,
              address: v['الحي / العنوان']!,
              number: v['رقم الاشتراك']!,
              startingMilli: parseFixed(v['قراءة البداية']!, 3),
            );
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('جولات القراءة والفوترة'),
      actions: [
        IconButton(
          tooltip: 'كشف الحساب',
          onPressed: () => context.push('/cycle-statement'),
          icon: const Icon(Icons.receipt_long_outlined),
        ),
      ],
    ),
    body: ListView(
      padding: PortalTokens.pagePadding,
      children: [
        Text(
          'قراءات منظمة وفاتورة واحدة لكل مشترك',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: PortalTokens.lg),
        PortalActionButton(
          label: 'فتح جولة',
          onPressed: () => featureAction(context, () async {
            final date = await showDatePicker(
              context: context,
              initialDate: DateTime.now(),
              firstDate: DateTime(2020),
              lastDate: DateTime.now(),
            );
            if (date != null) {
              await ref
                  .read(roundsRepositoryProvider)
                  .openRound(DateTime.utc(date.year, date.month, date.day));
            }
          }),
        ),
        TextButton(
          onPressed: () => context.push('/billing-settings'),
          child: const Text('إعدادات الفوترة — احفظها قبل فتح جولة'),
        ),
        const SizedBox(height: PortalTokens.sm),
        OutlinedButton.icon(
          onPressed: () => add(context, ref),
          icon: const Icon(Icons.person_add_outlined),
          label: const Text('إضافة مشترك'),
        ),
        const SizedBox(height: PortalTokens.sm),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const SubscriberImportScreen(),
            ),
          ),
          icon: const Icon(Icons.upload_file),
          label: const Text('استيراد مشتركين من Excel'),
        ),
        const SizedBox(height: PortalTokens.sm),
        Consumer(
          builder: (context, ref, _) {
            final docs = ref
                .watch(billingSubscribersProvider)
                .valueOrNull
                ?.docs;
            return OutlinedButton.icon(
              onPressed: docs == null || docs.isEmpty || exportingLabels
                  ? null
                  : () => exportLabels(
                      docs
                          .map(
                            (doc) => MeterLabel(
                              doc.id,
                              doc.data()['name'] as String,
                            ),
                          )
                          .toList(),
                    ),
              icon: const Icon(Icons.print_outlined),
              label: Text(
                exportingLabels
                    ? 'جارٍ تجهيز الملصقات…'
                    : 'تصدير ملصقات العدادات PDF',
              ),
            );
          },
        ),
        const SizedBox(height: PortalTokens.md),
        const PortalSection('الجولات'),
        FeatureData(
          value: ref.watch(billingRoundsProvider),
          retry: () => ref.invalidate(billingRoundsProvider),
          builder: (s) {
            final rows = [...s.docs]
              ..sort(
                (a, b) => (b.data()['date'] as int).compareTo(
                  a.data()['date'] as int,
                ),
              );
            return rows.isEmpty
                ? const PortalEmptyState('أضف المشتركين ثم افتح أول جولة')
                : Column(
                    children: [
                      for (final d in rows)
                        Padding(
                          padding: const EdgeInsets.only(
                            bottom: PortalTokens.lg,
                          ),
                          child: RoundOverviewCard(id: d.id, data: d.data()),
                        ),
                    ],
                  );
          },
        ),
      ],
    ),
  );
}

class RoundOverviewCard extends ConsumerWidget {
  final String id;
  final Map<String, dynamic> data;
  const RoundOverviewCard({super.key, required this.id, required this.data});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = data['status'];
    final closed = state == 'closed';
    final published =
        closed && ref.watch(roundPublishedProvider(id)).valueOrNull == true;
    final total = (data['subscriberIds'] as List).length;
    final progress = closed
        ? total
        : ref.watch(roundReadingsProvider(id)).valueOrNull?.size;
    final label = published
        ? 'منشورة'
        : {
                'preparing': 'قيد التحضير',
                'open': 'مفتوحة',
                'closing': 'قيد إصدار الفواتير',
                'closed': 'مغلقة',
                'cancelled': 'ملغاة',
              }[state] ??
              'قيد التحضير';
    final action = published
        ? 'عرض كشف الحساب'
        : closed
        ? 'إرسال الفواتير'
        : state == 'preparing'
        ? 'متابعة التحضير'
        : state == 'closing'
        ? 'استئناف إصدار الفواتير'
        : 'متابعة القراءات';
    return PortalPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'جولة القراءة',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              PortalStatusChip(
                label: label,
                tone: published
                    ? PortalTone.success
                    : closed
                    ? PortalTone.stopped
                    : PortalTone.working,
                icon: published
                    ? Icons.done_all
                    : closed
                    ? Icons.lock_outline
                    : Icons.electric_meter_outlined,
              ),
            ],
          ),
          const SizedBox(height: PortalTokens.md),
          PortalLabelValue(
            label: 'تاريخ الجولة',
            value: DateTime.fromMillisecondsSinceEpoch(
              data['date'],
              isUtc: true,
            ).toIso8601String().substring(0, 10),
          ),
          PortalLabelValue(label: 'المشتركون', value: '$total'),
          PortalLabelValue(
            label: 'القراءات المسجلة',
            value: '${progress ?? '—'} / $total',
          ),
          if (progress != null)
            LinearProgressIndicator(
              value: total == 0 ? 0 : (progress / total).clamp(0, 1),
              semanticsLabel: 'تقدم تسجيل القراءات',
            ),
          const SizedBox(height: PortalTokens.lg),
          FilledButton.tonal(
            onPressed: () => context.push(
              published
                  ? '/cycle-statement'
                  : closed
                  ? '/distribution'
                  : '/round/$id',
            ),
            child: Text(action),
          ),
          if (closed)
            TextButton(
              onPressed: () => context.push('/round/$id'),
              child: const Text('تفاصيل الجولة'),
            ),
        ],
      ),
    );
  }
}

Future<Uint8List> generateMeterLabels(
  ({List<MeterLabel> labels, ByteData font}) input,
) => buildMeterLabels(input.labels, input.font);
