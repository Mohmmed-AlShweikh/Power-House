import 'package:cloud_firestore/cloud_firestore.dart';
import '../rounds/providers.dart';
import '../rounds/owner_subscribers.dart';
import '../../providers/tenant_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:generator_portal/views/widgets/portal_numeric_field.dart';
import '../../views/widgets/profile_edit_sheet.dart';
import '../../views/widgets/portal_button_progress.dart';
import '../../views/widgets/portal_keyboard.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_provider.dart';
import '../../services/credential_service.dart';
import '../../theme/portal_tokens.dart';
import '../../views/widgets/portal_components.dart';
import '../../views/widgets/portal_number.dart';
import '../billing_settings/models.dart';
import '../billing_shared/widgets.dart';
import 'models.dart';
import 'providers.dart';

class MeterStaffScreen extends ConsumerStatefulWidget {
  const MeterStaffScreen({super.key});

  @override
  ConsumerState<MeterStaffScreen> createState() => _MeterStaffScreenState();
}

class _MeterStaffScreenState extends ConsumerState<MeterStaffScreen> {
  String? _pending;

  Future<void> _run(
    String key,
    Future<void> Function() operation, {
    required String success,
    required String path,
  }) async {
    if (_pending != null) return;
    setState(() => _pending = key);
    try {
      await featureAction(context, operation,
          successMessage: success, diagnosticPath: path);
    } finally {
      if (mounted) setState(() => _pending = null);
    }
  }

  Future<void> _invite() async {
    const period = 'الصلاحية بالأيام (0 بلا انتهاء)';
    final input = await featureForm(
      context,
      'دعوة عامل',
      {period: '7'},
      integers: {period},
    );
    if (input == null || !mounted) return;
    await _run('invite', () async {
      final days = int.parse(input[period]!);
      if (days < 0 || days > 366) {
        throw const FormatException('الصلاحية بين 0 و366 يوماً');
      }
      await ref.read(meteringRepositoryProvider).invite(
            expiresAt: days == 0
                ? 0
                : DateTime.now()
                    .add(Duration(days: days))
                    .millisecondsSinceEpoch,
          );
    }, success: 'تم إنشاء رمز الدعوة', path: 'meterInvites');
  }

  Future<void> _setActive(String uid, bool active) async {
    if (!await featureConfirm(context,
            active ? 'إلغاء صلاحية العامل؟' : 'إرجاع صلاحية العامل؟') ||
        !mounted) {
      return;
    }
    final repository = ref.read(meteringRepositoryProvider);
    await _run(
        'staff/$uid',
        () => active
            ? repository.revokeReader(uid)
            : repository.restoreReader(uid),
        success: active ? 'تم إلغاء الصلاحية' : 'تم إرجاع الصلاحية',
        path: 'meterStaff / users');
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _pending == null;
    final activeSubscribers = ref.watch(billingSubscribersProvider).valueOrNull;
    final counts = <String, int>{};
    for (final r in activeSubscribers?.docs ?? []) {
      final data = r.data();
      final uid = data['readerUid'];
      if (data['active'] == true && uid is String) {
        counts.update(uid, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    return Scaffold(
      appBar: AppBar(title: const Text('عمال قراءة العدادات')),
      body: ListView(
        padding: PortalTokens.pagePadding,
        children: [
          ElevatedButton(
            onPressed: enabled ? _invite : null,
            child: _pending == 'invite'
                ? const PortalButtonProgress('جارٍ إنشاء الدعوة…')
                : const Text('إنشاء رمز دعوة'),
          ),
          const PortalSection('الدعوات (تُستخدم مرة واحدة)'),
          FeatureData(
            value: ref.watch(meterInvitesProvider),
            retry: () => ref.invalidate(meterInvitesProvider),
            builder: (s) => Column(
              children: [
                for (final d in s.docs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: PortalTokens.md),
                    child: PortalPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SelectableText(d.id,
                              textDirection: TextDirection.ltr),
                          Text(
                            d.data()['revoked'] == true
                                ? 'ملغاة'
                                : d.data()['usedBy'] != ''
                                    ? 'مستخدمة'
                                    : 'متاحة',
                          ),
                          if (d.data()['revoked'] == false)
                            TextButton(
                              onPressed: enabled
                                  ? () => _run(
                                        'invite/${d.id}',
                                        () => ref
                                            .read(meteringRepositoryProvider)
                                            .revokeInvite(d.id),
                                        success: 'تم إلغاء الدعوة',
                                        path: 'meterInvites',
                                      )
                                  : null,
                              child: _pending == 'invite/${d.id}'
                                  ? const PortalButtonProgress(
                                      'جارٍ إلغاء الدعوة…')
                                  : const Text('إلغاء الدعوة'),
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const PortalSection('العمال'),
          TextButton(
            onPressed: enabled
                ? () => _run(
                      'refresh',
                      () => ref
                          .read(roundsRepositoryProvider)
                          .refreshReaderSubscriberViews(),
                      success: 'تم تحديث قوائم العرض للعمال',
                      path: 'billingSubscribers / readerSubscriberViews',
                    )
                : null,
            child: _pending == 'refresh'
                ? const PortalButtonProgress('جارٍ التحديث…')
                : const Wrap(
                    spacing: PortalTokens.sm,
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Icon(Icons.sync),
                      Text('تحديث قوائم العرض للعمال')
                    ],
                  ),
          ),
          const SizedBox(height: PortalTokens.sm),
          FeatureData(
            value: ref.watch(meterStaffProvider),
            retry: () => ref.invalidate(meterStaffProvider),
            builder: (s) => s.docs.isEmpty
                ? const PortalEmptyState(
                    'لا يوجد عمال؛ أنشئ دعوة وشارك رمزها مع العامل',
                  )
                : Column(
                    children: [
                      for (final d in s.docs)
                        Padding(
                          padding:
                              const EdgeInsets.only(bottom: PortalTokens.md),
                          child: PortalPanel(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.badge_outlined),
                                  title: Text(d.data()['name'] as String? ??
                                      'عامل قراءة'),
                                  subtitle: Text(
                                    '${d.data()['active'] == true ? 'نشط' : 'ملغى'} · '
                                    '${activeSubscribers == null ? '—' : counts[d.id] ?? 0} مشترك',
                                  ),
                                ),
                                Wrap(
                                  spacing: PortalTokens.sm,
                                  runSpacing: PortalTokens.xs,
                                  children: [
                                    TextButton(
                                      onPressed: enabled
                                          ? () => _setActive(
                                              d.id, d.data()['active'] == true)
                                          : null,
                                      child: _pending == 'staff/${d.id}'
                                          ? const PortalButtonProgress(
                                              'جارٍ حفظ الصلاحية…')
                                          : Text(d.data()['active'] == true
                                              ? 'إلغاء الصلاحية'
                                              : 'إرجاع الصلاحية'),
                                    ),
                                    if (d.data()['active'] == true)
                                      TextButton.icon(
                                        icon: const Icon(
                                            Icons.group_add_outlined),
                                        label: const Text('إسناد مشتركين'),
                                        onPressed: enabled
                                            ? () async {
                                                ScaffoldMessenger.of(context)
                                                    .hideCurrentSnackBar();
                                                final saved =
                                                    await Navigator.of(context)
                                                        .push<bool>(
                                                            MaterialPageRoute(
                                                  builder: (_) =>
                                                      AssignReaderSubscribersScreen(
                                                          uid: d.id),
                                                ));
                                                if (saved == true &&
                                                    context.mounted) {
                                                  ScaffoldMessenger.of(context)
                                                      .showSnackBar(
                                                    const SnackBar(
                                                        content: Text(
                                                            'تم إسناد المشتركين')),
                                                  );
                                                }
                                              }
                                            : null,
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// Accessible only to a verified account that began worker registration.
class ReaderRegistrationRetryScreen extends ConsumerWidget {
  const ReaderRegistrationRetryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => PortalPage(
    title: 'إكمال تسجيل عامل القراءة',
    subtitle: 'بوابة المولدات',
    reserveNavigation: false,
    children: [
      const PortalPanel(
        child: Text(
          'تعذّر قبول الدعوة. تحقق من الاتصال وأعد إدخال الرمز، أو اطلب رمزاً جديداً من صاحب المولد.',
        ),
      ),
      PortalActionButton(
        label: 'إدخال رمز الدعوة',
        onPressed: () async {
          final input = await featureForm(context, 'رمز الدعوة', {
            'رمز الدعوة': '',
          });
          if (input == null || !context.mounted) return;
          await featureAction(context, () async {
            final code = input.values.single.trim().toLowerCase();
            if (!validMeterInviteCode(code)) {
              throw const FormatException('أدخل رمز دعوة صالحاً من صاحب المولد');
            }
            await ref.read(authProvider.notifier).retryReaderEnrollment(code);
          });
        },
      ),
      TextButton(
        onPressed: () => ref.read(authProvider.notifier).signOut(),
        child: const Text('تسجيل الخروج'),
      ),
    ],
  );
}

class MeterReaderScreen extends ConsumerStatefulWidget {
  const MeterReaderScreen({super.key});

  @override
  ConsumerState<MeterReaderScreen> createState() => _MeterReaderScreenState();
}

class _MeterReaderScreenState extends ConsumerState<MeterReaderScreen> {
  String query = '';
  final _shownRoundIds = <String>{};

  Future<void> _announceOpenRound(String roundId, int count) async {
    final uid = ref.read(authProvider).user?.uid ?? '';
    final gid = ref.read(tenantIdProvider);
    final key = 'announced-reader-round-v1/$uid/$gid';
    if (!_shownRoundIds.add('$key/$roundId')) return;
    try {
      final preferences = await SharedPreferences.getInstance();
      if (preferences.getString(key) == roundId) return;
      if (!mounted) return;
      await preferences.setString(key, roundId);
    } catch (_) {
      // The in-app announcement still works if device preferences fail.
    }
    if (!mounted ||
        ref.read(authProvider).user?.uid != uid ||
        ref.read(tenantIdProvider) != gid ||
        ref.read(readerOpenRoundProvider).valueOrNull?.data()?['roundId'] !=
            roundId ||
        ref.read(readerOpenRoundProvider).valueOrNull?.data()?['status'] !=
            'open') {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('فُتحت جولة قراءة جديدة، لديك $count مشتركاً')),
    );
  }

  void openReading(MeterAssignment row) {
    if (ref.read(readerOpenRoundProvider).valueOrNull?.data()?['status'] !=
            'open' ||
        !(ref
                .read(meterAssignmentsProvider)
                .valueOrNull
                ?.any((current) => current.id == row.id) ??
            false)) {
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('تسجيل قراءة العداد')),
          body: ListView(
            padding: PortalTokens.pagePadding,
            children: [
              MeterEntry(key: ValueKey(row.id), row: row, standalone: true),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> scan() async {
    final code = await Navigator.of(
      context,
    ).push(MaterialPageRoute<String>(builder: (_) => const _MeterQrScanner()));
    if (!mounted || code == null) return;

    final rows = ref.read(meterAssignmentsProvider).valueOrNull ?? [];
    final row = assignedMeterForQr(rows, code);
    if (row != null) {
      openReading(row);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('الرمز لا يطابق عداداً مسنداً لك في الجولة الحالية'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final roundState = ref.watch(readerOpenRoundProvider);
    final round = roundState.valueOrNull?.data();
    final open = round?['status'] == 'open';
    ref.listen(meterAssignmentSnapshotProvider, (_, state) {
      final snapshot = state.valueOrNull;
      final active = ref.read(readerOpenRoundProvider).valueOrNull?.data();
      final id = active?['roundId'];
      if (active?['status'] == 'open' &&
          id is String &&
          snapshot != null &&
          !snapshot.metadata.isFromCache) {
        unawaited(_announceOpenRound(id, snapshot.docs.length));
      }
    });
    return Scaffold(
      appBar: AppBar(
        title: const Text('قراءة العدادات'),
        actions: [
          IconButton(
            tooltip: 'بياناتي',
            onPressed: () => showPortalFormSheet(
              context: context,
              builder: (_) => const ProfileEditSheet(),
            ),
            icon: const Icon(Icons.person_outline),
          ),
          IconButton(
            tooltip: 'تسجيل الخروج',
            onPressed: () => ref.read(authProvider.notifier).signOut(),
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: FeatureData(
        value: roundState,
        retry: () => ref.invalidate(readerOpenRoundProvider),
        builder: (_) => open ? _currentRound() : _betweenRounds(),
      ),
    );
  }

  Widget _betweenRounds() {
    final last = ref.watch(lastReaderReadingProvider);
    final row = last.valueOrNull;
    final history = row?['roundId'] is String
        ? ref.watch(readerRoundHistoryProvider(row!['roundId'] as String))
        : null;
    final latest = row?['updatedAt'];
    final label = latest is Timestamp
        ? MaterialLocalizations.of(context).formatCompactDate(latest.toDate())
        : null;
    final term = query.trim().toLowerCase();
    return ListView(
      padding: PortalTokens.pagePadding,
      children: [
        const PortalPanel(
          child: Text(
            'لا توجد جولة قراءة مفتوحة حالياً. سيصلك إشعار عند فتح جولة جديدة.',
          ),
        ),
        const SizedBox(height: PortalTokens.md),
        const PortalSection('ملخص آخر جولة'),
        if (last.isLoading || (history?.isLoading ?? false))
          const LinearProgressIndicator()
        else if (last.hasError || (history?.hasError ?? false))
          TextButton(
            onPressed: () {
              ref.invalidate(lastReaderReadingProvider);
              if (row?['roundId'] is String) {
                ref.invalidate(
                  readerRoundHistoryProvider(row!['roundId'] as String),
                );
              }
            },
            child: const Text('تعذّر تحميل الملخص، أعد المحاولة'),
          )
        else if (row == null)
          const Text('لم تسجّل أي قراءات بعد')
        else ...[
          if (history?.valueOrNull case final snapshot?)
            Text('عدد المشتركين الذين قرأت عداداتهم: ${snapshot.docs.length}'),
          if (label != null) Text('تاريخ آخر قراءة: $label'),
        ],
        const SizedBox(height: PortalTokens.md),
        const PortalActionButton(label: 'تسجيل قراءة جديدة', onPressed: null),
        const SizedBox(height: PortalTokens.md),
        TextField(
          onChanged: (value) => setState(() => query = value),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            labelText: 'ابحث بالاسم أو رقم الاشتراك',
          ),
        ),
        const SizedBox(height: PortalTokens.md),
        FeatureData(
          value: ref.watch(readerSubscriberViewsProvider),
          retry: () => ref.invalidate(readerSubscriberViewsProvider),
          builder: (rows) {
            final filtered = rows.where((row) => row.matches(term)).toList();
            return filtered.isEmpty
                ? PortalEmptyState(
                    rows.isEmpty
                        ? 'لا توجد اشتراكات متاحة للعرض'
                        : 'لا توجد عدادات تطابق البحث',
                  )
                : Column(
                    children: [
                      for (final row in filtered)
                        ListTile(
                          title: Text(row.name),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (row.number.isNotEmpty) PortalNumber('رقم الاشتراك: ${row.number}'),
                              PortalNumber(
                                'القراءة السابقة: ${formatFixed(row.previousMilli, 3)}',
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
          },
        ),
      ],
    );
  }

  Widget _currentRound() => FeatureData(
    value: ref.watch(meterAssignmentsProvider),
    retry: () => ref.invalidate(meterAssignmentSnapshotProvider),
    builder: (rows) {
      final roundStatus = ref
          .watch(readerOpenRoundProvider)
          .valueOrNull
          ?.data()?['status'];
      final outbox = ref.watch(readingOutboxProvider);
      final snapshot = ref.watch(meterAssignmentSnapshotProvider).valueOrNull;
      final term = query.trim().toLowerCase();
      final matches = rows
          .where(
            (row) =>
                row.name.toLowerCase().contains(term) ||
                row.number.toLowerCase().contains(term),
          )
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
                                  subtitle: Text(formatFixed(entry.current, 3)),
                                  onTap: rows.any((row) => row.id == entry.id)
                                      ? () {
                                          Navigator.of(dialogContext).pop();
                                          openReading(
                                            rows.firstWhere(
                                              (row) => row.id == entry.id,
                                            ),
                                          );
                                        }
                                      : null,
                                );
                              },
                            ),
                          ),
                        ),
                      );
                    },
                    child: Text('قراءات تعذرت مزامنتها: ${outbox.failedCount}'),
                  ),
                if (rows.isNotEmpty) ...[
                  Text(
                    snapshot?.metadata.isFromCache == true
                        ? 'عدادات محفوظة على الجهاز: ${rows.length}'
                        : 'العدادات الجاهزة للقراءة: ${rows.length}',
                  ),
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
                      PortalEmptyState(
                        rows.isNotEmpty
                            ? 'لا توجد عدادات تطابق البحث'
                            : switch (roundStatus) {
                                'preparing' =>
                                  'الجولة قيد التحضير؛ ستظهر عداداتك عند فتحها',
                                'open' =>
                                  'جولة مفتوحة لكن لا توجد عدادات مسندة لك',
                                _ => 'لا توجد جولة مفتوحة',
                              },
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: PortalTokens.pagePadding,
                    itemCount: matches.length,
                    itemBuilder: (context, index) {
                      final row = matches[index];
                      return ListTile(
                        title: Text(row.name),
                        subtitle: Text([row.address, row.number].where((value) => value.isNotEmpty).join(' • ')),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => openReading(row),
                      );
                    },
                  ),
          ),
        ],
      );
    },
  );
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
        child: Text('تعذر تشغيل الكاميرا. تحقق من الإذن أو ابحث عن العداد.'),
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
          context,
          'قفزة أكبر من ثلاثة أضعاف المتوسط؛ تأكيد القراءة؟',
        );
        if (!confirmed) return;
      }
      if (widget.standalone) {
        if (!mounted || !_canRecord) return;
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
      unawaited(
        pending
            .then((_) {
              if (mounted) setState(() => message = 'تم الحفظ');
            })
            .catchError((Object e) {
              if (mounted) {
                setState(
                  () => message = e is StateError
                      ? e.message.toString()
                      : 'تعذر المزامنة؛ راجع القراءة والصلاحية ثم أعد الحفظ',
                );
              }
            }),
      );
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

  bool get _canRecord {
    final round = ref.read(readerOpenRoundProvider).valueOrNull?.data();
    return round?['status'] == 'open' &&
        round?['roundId'] == widget.row.roundId &&
        (ref
                .read(meterAssignmentsProvider)
                .valueOrNull
                ?.any((row) => row.id == widget.row.id) ??
            false);
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    if (widget.standalone) {
      ref.watch(readerOpenRoundProvider);
      ref.watch(meterAssignmentsProvider);
      if (!_canRecord) {
        return const PortalEmptyState('تسجيل القراءة غير متاح لهذه الجولة');
      }
    }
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
            Text([row.address, row.number].where((value) => value.isNotEmpty).join(' • ')),
            PortalLabelValue(
              label: 'القراءة السابقة',
              value: formatFixed(row.previousMilli, 3),
            ),
            if (row.outstandingAgorot case final amount?)
              PortalLabelValue(
                label: 'إجمالي المتبقي عند تجهيز الجولة',
                value: '₪${formatFixed(amount, 2)}',
              ),
            PortalNumericField(
              controller: input,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textInputAction: TextInputAction.next,
              onSubmitted: (_) => save(),
              decoration: const InputDecoration(labelText: 'القراءة الحالية'),
            ),
            if (saved.valueOrNull != null)
              PortalNumber(
                'المحفوظة: ${formatFixed(saved.valueOrNull!.currentMilli, 3)}',
              ),
            if (queued != null)
              Text(
                '${queued.failed ? 'تعذر المزامنة' : 'بانتظار المزامنة'}: ${formatFixed(queued.current, 3)}',
              )
            else
              Text(
                saved.valueOrNull?.pending == true
                    ? 'بانتظار المزامنة'
                    : message ??
                          (saved.valueOrNull != null
                              ? 'تم الحفظ'
                              : 'لم تُسجّل بعد'),
              ),
            TextButton.icon(
              focusNode: saveFocus,
              onPressed: save,
              icon: const Icon(Icons.save_outlined),
              label: Text(
                !widget.standalone ? 'حفظ والانتقال للتالي' : 'حفظ القراءة',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
