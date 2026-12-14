import 'package:generator_portal/views/widgets/portal_numeric_field.dart';
import '../../views/widgets/profile_edit_sheet.dart';
import '../../views/widgets/portal_keyboard.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_provider.dart';
import '../../theme/portal_tokens.dart';
import '../../views/widgets/portal_components.dart';
import '../../views/widgets/portal_number.dart';
import '../billing_settings/models.dart';
import '../billing_shared/widgets.dart';
import 'models.dart';
import 'providers.dart';

class MeterStaffScreen extends ConsumerWidget {
  const MeterStaffScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
      appBar: AppBar(title: const Text('عمال قراءة العدادات')),
      body: ListView(padding: PortalTokens.pagePadding, children: [
        PortalActionButton(
            label: 'إنشاء رمز دعوة',
            onPressed: () async {
              final input = await featureForm(context, 'دعوة عامل',
                  {'الصلاحية بالأيام (0 بلا انتهاء)': '7'},
                  numeric: {'الصلاحية بالأيام (0 بلا انتهاء)'});
              if (input == null || !context.mounted) return;
              await featureAction(context, () async {
                final days = int.parse(input.values.single);
                if (days < 0 || days > 366) {
                  throw const FormatException('الصلاحية بين 0 و366 يوماً');
                }
                await ref.read(meteringRepositoryProvider).invite(
                    expiresAt: days == 0
                        ? 0
                        : DateTime.now()
                            .add(Duration(days: days))
                            .millisecondsSinceEpoch);
              });
            }),
        const PortalSection('الدعوات (تُستخدم مرة واحدة)'),
        FeatureData(
            value: ref.watch(meterInvitesProvider),
            retry: () => ref.invalidate(meterInvitesProvider),
            builder: (s) => Column(children: [
                  for (final d in s.docs)
                    PortalPanel(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                          SelectableText(d.id,
                              textDirection: TextDirection.ltr),
                          Text(d.data()['revoked'] == true
                              ? 'ملغاة'
                              : d.data()['usedBy'] != ''
                                  ? 'مستخدمة'
                                  : 'متاحة'),
                          if (d.data()['revoked'] == false)
                            TextButton(
                                onPressed: () => featureAction(
                                    context,
                                    () => ref
                                        .read(meteringRepositoryProvider)
                                        .revokeInvite(d.id)),
                                child: const Text('إلغاء الدعوة'))
                        ]))
                ])),
        const PortalSection('العمال'),
        FeatureData(
            value: ref.watch(meterStaffProvider),
            retry: () => ref.invalidate(meterStaffProvider),
            builder: (s) => s.docs.isEmpty
                ? const PortalEmptyState(
                    'لا يوجد عمال؛ أنشئ دعوة وشارك رمزها مع العامل')
                : Column(children: [
                    for (final d in s.docs)
                      ListTile(
                          leading: const Icon(Icons.badge_outlined),
                          title: Text(d.data()['name']),
                          subtitle: Text(d.data()['active'] ? 'نشط' : 'ملغى'),
                          trailing: d.data()['active']
                              ? TextButton(
                                  onPressed: () async {
                                    if (await featureConfirm(
                                            context, 'إلغاء صلاحية العامل؟') &&
                                        context.mounted) {
                                      await featureAction(
                                          context,
                                          () => ref
                                              .read(meteringRepositoryProvider)
                                              .revokeReader(d.id));
                                    }
                                  },
                                  child: const Text('إلغاء الصلاحية'))
                              : null)
                  ]))
      ]));
}

class ReaderJoinScreen extends ConsumerWidget {
  const ReaderJoinScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
      appBar: AppBar(title: const Text('الانضمام كقارئ عدادات')),
      body: Padding(
          padding: PortalTokens.pagePadding,
          child: Column(children: [
            const Text(
                'أنشئ حساب البريد وتحقق منه أولاً، ثم أدخل دعوة صاحب المولد. لا تتيح صلاحية العامل الاطلاع على الأموال.'),
            PortalActionButton(
                label: 'إدخال رمز الدعوة',
                onPressed: () async {
                  final v = await featureForm(context, 'بيانات العامل',
                      {'الاسم': '', 'رمز الدعوة': ''});
                  if (v == null || !context.mounted) return;
                  await featureAction(context, () async {
                    final auth = ref.read(authProvider);
                    await ref.read(meteringRepositoryProvider).join(
                        uid: auth.user!.uid,
                        email: auth.user!.email!,
                        code: v['رمز الدعوة']!,
                        name: v['الاسم']!);
                    await ref.read(authProvider.notifier).reloadProfile();
                  });
                })
          ])));
}

class MeterReaderScreen extends ConsumerStatefulWidget {
  const MeterReaderScreen({super.key});

  @override
  ConsumerState<MeterReaderScreen> createState() => _MeterReaderScreenState();
}

class _MeterReaderScreenState extends ConsumerState<MeterReaderScreen> {
  String query = '';

  void openReading(MeterAssignment row) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => Scaffold(
        appBar: AppBar(title: const Text('تسجيل قراءة العداد')),
        body: ListView(
          padding: PortalTokens.pagePadding,
          children: [
            MeterEntry(key: ValueKey(row.id), row: row, standalone: true),
          ],
        ),
      ),
    ));
  }

  Future<void> scan() async {
    final code = await Navigator.of(context).push(MaterialPageRoute<String>(
      builder: (_) => const _MeterQrScanner(),
    ));
    if (!mounted || code == null) return;

    final rows = ref.read(meterAssignmentsProvider).valueOrNull ?? [];
    final row = assignedMeterForQr(rows, code);
    if (row != null) {
      openReading(row);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('الرمز لا يطابق عداداً مسنداً لك في الجولة الحالية'),
    ));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('قراءة العدادات'), actions: [
        IconButton(
            tooltip: 'بياناتي',
            onPressed: () => showPortalFormSheet(
                context: context, builder: (_) => const ProfileEditSheet()),
            icon: const Icon(Icons.person_outline)),
        IconButton(
            tooltip: 'تسجيل الخروج',
            onPressed: () => ref.read(authProvider.notifier).signOut(),
            icon: const Icon(Icons.logout))
      ]),
      body: FeatureData(
        value: ref.watch(meterAssignmentsProvider),
        retry: () => ref.invalidate(meterAssignmentSnapshotProvider),
        builder: (rows) {
          final roundStatus =
              ref.watch(readerOpenRoundProvider).valueOrNull?.data()?['status'];
          final outbox = ref.watch(readingOutboxProvider);
          final snapshot =
              ref.watch(meterAssignmentSnapshotProvider).valueOrNull;
          final term = query.trim().toLowerCase();
          final matches = rows
              .where((row) =>
                  row.name.toLowerCase().contains(term) ||
                  row.number.toLowerCase().contains(term))
              .toList();
          return Column(
            children: [
              Padding(
                padding: PortalTokens.pagePadding,
                child: Column(
                  children: [
                    const ContactCompletionPrompt(),
                    if (outbox.pendingCount > 0)
                      Text('قراءات بانتظار المزامنة: ${outbox.pendingCount}'),
                    if (outbox.failedCount > 0)
                      TextButton(
                        onPressed: () {
                          final failed = outbox.saved.values
                              .where((e) => e.failed)
                              .toList();
                          showDialog<void>(
                            context: context,
                            builder: (dialogContext) => AlertDialog(
                              title: const Text('القراءات التي تعذرت مزامنتها'),
                              content: SizedBox(
                                width: double.maxFinite,
                                height: 300,
                                child: ListView.builder(
                                  itemCount: failed.length,
                                  itemBuilder: (_, index) {
                                    final entry = failed[index];
                                    return ListTile(
                                      title: Text(entry.name),
                                      subtitle:
                                          Text(formatFixed(entry.current, 3)),
                                      onTap: rows
                                              .any((row) => row.id == entry.id)
                                          ? () {
                                              Navigator.of(dialogContext).pop();
                                              openReading(rows.firstWhere(
                                                  (row) => row.id == entry.id));
                                            }
                                          : null,
                                    );
                                  },
                                ),
                              ),
                            ),
                          );
                        },
                        child: Text(
                            'قراءات تعذرت مزامنتها: ${outbox.failedCount}'),
                      ),
                    if (rows.isNotEmpty) ...[
                      Text(snapshot?.metadata.isFromCache == true
                          ? 'عدادات محفوظة على الجهاز: ${rows.length}'
                          : 'العدادات الجاهزة للقراءة: ${rows.length}'),
                      TextField(
                        onChanged: (value) => setState(() => query = value),
                        decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          labelText: 'ابحث بالاسم أو رقم الاشتراك',
                        ),
                      ),
                      if (!kIsWeb &&
                          (defaultTargetPlatform == TargetPlatform.android ||
                              defaultTargetPlatform == TargetPlatform.iOS))
                        TextButton.icon(
                          onPressed: scan,
                          icon: const Icon(Icons.qr_code_scanner),
                          label: const Text('مسح رمز العداد'),
                        ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: rows.isEmpty || matches.isEmpty
                    ? ListView(
                        padding: PortalTokens.pagePadding,
                        children: [
                          PortalEmptyState(rows.isNotEmpty
                              ? 'لا توجد عدادات تطابق البحث'
                              : switch (roundStatus) {
                                  'preparing' =>
                                    'الجولة قيد التحضير؛ ستظهر عداداتك عند فتحها',
                                  'open' =>
                                    'جولة مفتوحة لكن لا توجد عدادات مسندة لك',
                                  _ => 'لا توجد جولة مفتوحة',
                                }),
                        ],
                      )
                    : ListView.builder(
                        padding: PortalTokens.pagePadding,
                        itemCount: matches.length,
                        itemBuilder: (context, index) {
                          final row = matches[index];
                          return ListTile(
                            title: Text(row.name),
                            subtitle: Text('${row.address} • ${row.number}'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => openReading(row),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ));
}

class _MeterQrScanner extends StatefulWidget {
  const _MeterQrScanner();

  @override
  State<_MeterQrScanner> createState() => _MeterQrScannerState();
}

class _MeterQrScannerState extends State<_MeterQrScanner> {
  final controller = MobileScannerController(formats: [BarcodeFormat.qrCode]);
  bool detected = false;

  @override
  void dispose() {
    unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('مسح رمز العداد')),
        body: MobileScanner(
          controller: controller,
          errorBuilder: (context, error, child) => const Center(
            child:
                Text('تعذر تشغيل الكاميرا. تحقق من الإذن أو ابحث عن العداد.'),
          ),
          onDetect: (capture) {
            if (detected) return;
            for (final barcode in capture.barcodes) {
              final code = barcode.rawValue;
              if (code == null || code.isEmpty) continue;
              detected = true;
              Navigator.of(context).pop(code);
              return;
            }
          },
        ),
      );
}

class MeterEntry extends ConsumerStatefulWidget {
  final MeterAssignment row;
  final bool standalone;
  const MeterEntry({super.key, required this.row, this.standalone = false});
  @override
  ConsumerState<MeterEntry> createState() => _MeterEntryState();
}

class _MeterEntryState extends ConsumerState<MeterEntry> {
  final input = TextEditingController();
  final saveFocus = FocusNode(skipTraversal: true);
  String? message;

  @override
  void initState() {
    super.initState();
    if (widget.standalone) {
      final queued = ref.read(readingOutboxProvider).saved[widget.row.id];
      if (queued != null) input.text = formatFixed(queued.current, 3);
    }
  }

  @override
  void dispose() {
    input.dispose();
    saveFocus.dispose();
    super.dispose();
  }

  Future<void> save() async {
    try {
      final current = parseFixed(input.text, 3);
      if (widget.standalone &&
          (current < widget.row.previousMilli || current > 1000000000)) {
        throw const FormatException('قراءة خارج النطاق');
      }
      var confirmed = false;
      if (widget.row.abnormal(current)) {
        confirmed = await featureConfirm(
            context, 'قفزة أكبر من ثلاثة أضعاف المتوسط؛ تأكيد القراءة؟');
        if (!confirmed) return;
      }
      if (widget.standalone) {
        if (!mounted) return;
        await ref
            .read(readingOutboxProvider)
            .submit(widget.row, current, confirmed: confirmed);
        if (mounted) FocusScope.of(context).unfocus();
        return;
      }
      // Firestore persists this deterministic write offline. Do not block next entry.
      final pending = ref
          .read(meteringRepositoryProvider)
          .save(widget.row, current, confirmed: confirmed);
      setState(() => message = 'بانتظار المزامنة');
      if (mounted) FocusScope.of(context).nextFocus();
      unawaited(pending.then((_) {
        if (mounted) setState(() => message = 'تم الحفظ');
      }).catchError((Object e) {
        if (mounted) {
          setState(() => message = e is StateError
              ? e.message.toString()
              : 'تعذر المزامنة؛ راجع القراءة والصلاحية ثم أعد الحفظ');
        }
      }));
    } on FormatException {
      if (mounted) {
        setState(() => message = 'أدخل قراءة صحيحة لا تقل عن السابقة');
      }
    } catch (_) {
      if (mounted) {
        setState(() => message = 'تعذر حفظ القراءة على الجهاز. أعد المحاولة.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final saved = ref.watch(meterReadingProvider(row.id));
    final queued = widget.standalone
        ? ref.watch(readingOutboxProvider).saved[row.id]
        : null;
    return Padding(
        padding: const EdgeInsets.only(bottom: PortalTokens.lg),
        child: PortalPanel(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              Text(row.name, style: Theme.of(context).textTheme.titleLarge),
              Text('${row.address} • ${row.number}'),
              PortalLabelValue(
                  label: 'القراءة السابقة',
                  value: formatFixed(row.previousMilli, 3)),
              if (row.outstandingAgorot case final amount?)
                PortalLabelValue(
                  label: 'إجمالي المتبقي عند تجهيز الجولة',
                  value: '₪${formatFixed(amount, 2)}',
                ),
              PortalNumericField(
                  controller: input,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.next,
                  onSubmitted: (_) => save(),
                  decoration:
                      const InputDecoration(labelText: 'القراءة الحالية')),
              if (saved.valueOrNull != null)
                PortalNumber(
                    'المحفوظة: ${formatFixed(saved.valueOrNull!.currentMilli, 3)}'),
              if (queued != null)
                Text(
                    '${queued.failed ? 'تعذر المزامنة' : 'بانتظار المزامنة'}: ${formatFixed(queued.current, 3)}')
              else
                Text(saved.valueOrNull?.pending == true
                    ? 'بانتظار المزامنة'
                    : message ??
                        (saved.valueOrNull != null
                            ? 'تم الحفظ'
                            : 'لم تُسجّل بعد')),
              TextButton.icon(
                  focusNode: saveFocus,
                  onPressed: save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(!widget.standalone
                      ? 'حفظ والانتقال للتالي'
                      : 'حفظ القراءة'))
            ])));
  }
}
