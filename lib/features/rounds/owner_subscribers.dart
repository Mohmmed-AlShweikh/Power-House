import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../models/user_model.dart';
import '../../providers/data_provider.dart';
import '../../providers/auth_provider.dart';
import '../../services/firebase_service.dart';
import '../../theme/portal_tokens.dart';
import '../../views/screens/admin/subscriber_details_screen.dart';
import '../../views/widgets/portal_components.dart';
import '../../views/widgets/portal_button_progress.dart';
import '../../views/widgets/portal_number.dart';
import '../../views/widgets/portal_reason_dialog.dart';
import '../billing_settings/models.dart';
import '../billing_shared/widgets.dart';
import '../metering/models.dart';
import '../metering/providers.dart';
import 'providers.dart';
import 'repository.dart';
import 'selectors.dart';
import 'subscription_number.dart';
import 'subscriber_activation_email_sheet.dart';

typedef SubscriberMeter = ({String id, Map<String, dynamic> data});

class OwnerSubscribersTab extends ConsumerStatefulWidget {
  const OwnerSubscribersTab({super.key, required this.onJumpToBill});
  final ValueChanged<String> onJumpToBill;

  @override
  ConsumerState<OwnerSubscribersTab> createState() =>
      _OwnerSubscribersTabState();
}

class _OwnerSubscribersTabState extends ConsumerState<OwnerSubscribersTab> {
  final selected = <String>{};
  String search = '';
  bool assigning = false;

  @override
  Widget build(BuildContext context) {
    final ownerUid = ref.watch(authProvider.select((a) => a.user?.uid));
    final hasAuth = ownerUid != null;
    final meters = hasAuth ? ref.watch(billingSubscribersProvider) : null;
    final accounts = ref.watch(subscribersProvider);
    final workers =
        hasAuth ? ref.watch(meterStaffProvider).valueOrNull?.docs : null;
    final names = {
      for (final worker in workers ?? [])
        worker.id: worker.data()['name'] as String,
    };
    final people = {
      for (final p in accounts.valueOrNull ?? <UserProfile>[]) p.uid: p,
    };
    final rows =
        <({SubscriberMeter? meter, UserProfile? person, String name})>[];
    for (final item in meters?.valueOrNull?.docs ?? []) {
      final value = item.data();
      final person = people.remove(value['userId']);
      rows.add((
        meter: (id: item.id, data: value),
        person: person,
        name: value['name'] as String,
      ));
    }
    for (final person in people.values) {
      rows.add((meter: null, person: person, name: person.name));
    }
    final availableIds = {
      for (final row in rows)
        if (row.meter case final meter?)
          if (canAssignUnassignedSubscriber(meter.data, ownerUid)) meter.id,
    };
    final selection = selected.intersection(availableIds);
    rows.sort((a, b) => a.name.compareTo(b.name));
    final visible = rows
        .where(
          (r) => [
            r.name,
            r.meter?.data['number'],
            r.meter?.data['phone'] ?? r.person?.phone,
          ].any(
            (value) =>
                value != null &&
                value.toString().toLowerCase().contains(
                      search.toLowerCase(),
                    ),
          ),
        )
        .toList();
    return Column(
      children: [
        if (hasAuth)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              icon: const Icon(Icons.verified_user_outlined),
              label: const Text('تهيئة أرقام الاشتراك الخاصة'),
              onPressed: () async {
                if (!await featureConfirm(context,
                        'هيّئ الأرقام المستوردة سابقاً فقط إذا بقيت خاصة ولم تُطبع أو تُشارك مع غير أصحابها.') ||
                    !context.mounted) return;
                final repo = ref.read(roundsRepositoryProvider);
                try {
                  final count = await repo.activatePrivateImportedNumbers();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(
                          'تمت تهيئة $count اشتراك. الأرقام غير الآمنة لم تُفعّل.'),
                    ));
                  }
                } catch (error) {
                  if (context.mounted)
                    await featureAction(context, () async => throw error);
                }
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: TextField(
            onChanged: (value) => setState(() => search = value.trim()),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'بحث بالاسم أو رقم الجوال أو الاشتراك',
            ),
          ),
        ),
        if (selection.isNotEmpty || assigning)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: PortalTokens.gutter,
            ),
            child: Wrap(
              spacing: PortalTokens.sm,
              children: [
                FilledButton.tonal(
                  onPressed: assigning
                      ? null
                      : () async {
                          setState(() => assigning = true);
                          try {
                            final reader = await chooseReader(context,
                                includeOwner: false);
                            if (reader == null || !context.mounted) return;
                            await featureAction(context, () async {
                              await ref
                                  .read(roundsRepositoryProvider)
                                  .assignReaderBatch(selection, reader,
                                      onlyUnassigned: true);
                              if (mounted) {
                                setState(() => selected.removeAll(selection));
                              }
                            },
                                successMessage: 'تم إسناد المشتركين',
                                diagnosticPath:
                                    'billingSubscribers / readerSubscriberViews / meterAssignments');
                          } finally {
                            if (mounted) setState(() => assigning = false);
                          }
                        },
                  child: assigning
                      ? const PortalButtonProgress('جارٍ الإسناد…')
                      : Text('إسناد المحددين (${selection.length})'),
                ),
                TextButton(
                  onPressed: assigning ? null : () => setState(selected.clear),
                  child: const Text('إلغاء التحديد'),
                ),
              ],
            ),
          ),
        Expanded(
          child: visible.isEmpty
              ? (meters?.isLoading == true || accounts.isLoading)
                  ? const Center(child: CircularProgressIndicator())
                  : (meters?.hasError == true || accounts.hasError)
                      ? const PortalErrorState('تعذّر تحميل المشتركين')
                      : PortalEmptyState(
                          search.isEmpty
                              ? 'لا يوجد مشتركون'
                              : 'لا توجد نتائج للبحث',
                          icon: Icons.people_outline,
                        )
              : ListView.builder(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    PortalTokens.gutter,
                    PortalTokens.sm,
                    PortalTokens.gutter,
                    PortalTokens.navClearance +
                        MediaQuery.paddingOf(context).bottom,
                  ),
                  itemCount: visible.length +
                      (meters?.hasError == true || accounts.hasError ? 1 : 0),
                  itemBuilder: (context, i) {
                    if (i == visible.length) {
                      return TextButton(
                        onPressed: () {
                          ref.invalidate(billingSubscribersProvider);
                          ref.invalidate(subscribersProvider);
                        },
                        child: const Text(
                          'تعذّر تحميل بعض المشتركين، أعد المحاولة',
                        ),
                      );
                    }
                    final row = visible[i];
                    final meter = row.meter;
                    return Padding(
                      key: ValueKey<String>(meter?.id ?? row.person!.uid),
                      padding: const EdgeInsets.only(bottom: PortalTokens.md),
                      child: _OwnerSubscriberCard(
                        name: row.name,
                        meter: meter,
                        person: row.person,
                        workerName: names[meter?.data['readerUid']],
                        selected: meter != null && selection.contains(meter.id),
                        onSelect: meter == null ||
                                assigning ||
                                !availableIds.contains(meter.id)
                            ? null
                            : (checked) => setState(() {
                                  if (checked) {
                                    selected.add(meter.id);
                                  } else {
                                    selected.remove(meter.id);
                                  }
                                }),
                        onJumpToBill: widget.onJumpToBill,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

/// Secondary entry point: choose a worker first, then the subscribers.
class AssignReaderSubscribersScreen extends ConsumerStatefulWidget {
  const AssignReaderSubscribersScreen({super.key, required this.uid});
  final String uid;

  @override
  ConsumerState<AssignReaderSubscribersScreen> createState() =>
      _AssignReaderSubscribersState();
}

class _AssignReaderSubscribersState
    extends ConsumerState<AssignReaderSubscribersScreen> {
  final selected = <String>{};
  String search = '';
  bool saving = false;

  @override
  Widget build(BuildContext context) {
    final value = ref.watch(billingSubscribersProvider);
    final ownerUid = ref.watch(authProvider.select((a) => a.user?.uid));
    final eligible = value.valueOrNull?.docs
            .where((doc) => canAssignUnassignedSubscriber(doc.data(), ownerUid))
            .toList() ??
        [];
    final selection =
        selected.intersection(eligible.map((row) => row.id).toSet());
    final rows = eligible.where((row) {
      final data = row.data();
      return ('${data['name']} ${data['number']}')
          .toLowerCase()
          .contains(search);
    }).toList();
    rows.sort(
      (a, b) => ('${a.data()['name']}').compareTo('${b.data()['name']}'),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('إسناد مشتركين إلى عامل')),
      body: Padding(
        padding: PortalTokens.pagePadding,
        child: Column(
          children: [
            TextField(
              enabled: !saving,
              onChanged: (v) => setState(() => search = v.trim().toLowerCase()),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                labelText: 'بحث بالاسم أو رقم الاشتراك',
              ),
            ),
            const SizedBox(height: PortalTokens.sm),
            if (rows.isNotEmpty)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: saving
                      ? null
                      : () => setState(() {
                            final ids = rows.map((r) => r.id);
                            if (ids.every(selected.contains)) {
                              selected.removeAll(ids);
                            } else {
                              selected.addAll(ids);
                            }
                          }),
                  child: const Text('تبديل تحديد كل نتائج البحث'),
                ),
              ),
            Expanded(
              child: value.isLoading && rows.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : value.hasError
                      ? const PortalErrorState('تعذّر تحميل المشتركين')
                      : rows.isEmpty
                          ? PortalEmptyState(eligible.isEmpty
                              ? 'لا يوجد مشتركون غير مسندين'
                              : 'لا يوجد مشتركون مطابقون')
                          : ListView.builder(
                              itemCount: rows.length,
                              itemBuilder: (_, i) {
                                final r = rows[i];
                                final d = r.data();
                                return CheckboxListTile(
                                  value: selection.contains(r.id),
                                  onChanged: saving
                                      ? null
                                      : (checked) => setState(() {
                                            if (checked == true) {
                                              selected.add(r.id);
                                            } else {
                                              selected.remove(r.id);
                                            }
                                          }),
                                  title: Text(d['name'] as String),
                                  subtitle: Text('${d['number']}'),
                                );
                              },
                            ),
            ),
            SafeArea(
              top: false,
              child: FilledButton(
                onPressed: saving || selection.isEmpty
                    ? null
                    : () async {
                        setState(() => saving = true);
                        try {
                          await ref
                              .read(roundsRepositoryProvider)
                              .assignReaderBatch(
                                selection,
                                widget.uid,
                                onlyUnassigned: true,
                              );
                          if (context.mounted &&
                              ModalRoute.of(context)?.isCurrent == true) {
                            Navigator.pop(context, true);
                          }
                        } catch (error) {
                          if (context.mounted) {
                            await featureAction(
                              context,
                              () async => throw error,
                              diagnosticPath:
                                  'billingSubscribers / readerSubscriberViews / meterAssignments',
                            );
                          }
                        } finally {
                          if (mounted) setState(() => saving = false);
                        }
                      },
                child: saving
                    ? const PortalButtonProgress('جارٍ الإسناد…')
                    : Text('إسناد المحددين (${selection.length})'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OwnerSubscriberCard extends ConsumerWidget {
  const _OwnerSubscriberCard({
    required this.name,
    required this.meter,
    required this.person,
    required this.workerName,
    required this.selected,
    required this.onSelect,
    required this.onJumpToBill,
  });
  final String name;
  final SubscriberMeter? meter;
  final UserProfile? person;
  final String? workerName;
  final bool selected;
  final ValueChanged<bool>? onSelect;
  final ValueChanged<String> onJumpToBill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = meter?.data;
    final profile = person;
    final active = profile != null
        ? profile.subscriptionStatus == SubscriptionStatus.active
        : d?['active'] == true;
    final linked = (d?['userId'] as String? ?? '').isNotEmpty;
    return PortalPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (onSelect != null)
                Checkbox(
                  value: selected,
                  onChanged: (value) => onSelect!(value ?? false),
                  semanticLabel: 'تحديد $name',
                ),
              Expanded(
                child: Text(
                  name.isEmpty ? 'بدون اسم' : name,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'إجراءات المشترك',
                onSelected: (value) => _act(context, ref, value),
                itemBuilder: (_) => [
                  if (meter != null) ...[
                    const PopupMenuItem(
                      value: 'qr',
                      child: Text('رمز QR للعداد'),
                    ),
                    const PopupMenuItem(
                      value: 'reader',
                      child: Text('إسناد قارئ'),
                    ),
                    if (!linked && d?['active'] == true &&
                        numericSubscriptionNumber('${d?['number'] ?? ''}'))
                      const PopupMenuItem(
                        value: 'activation-email',
                        child: Text('تحديد بريد التفعيل'),
                      ),
                  ],
                  const PopupMenuItem(value: 'edit', child: Text('تعديل')),
                  if (profile != null) ...[
                    const PopupMenuItem(
                      value: 'details',
                      child: Text('تفاصيل الحساب والفواتير'),
                    ),
                    PopupMenuItem(
                      value: 'status',
                      child: Text(active ? 'إيقاف الحساب' : 'تفعيل الحساب'),
                    ),
                  ],
                ],
              ),
            ],
          ),
          PortalLabelValue(
            label: 'رقم الاشتراك',
            value: '${d?['number'] ?? '—'}',
          ),
          PortalLabelValue(
            label: 'رقم الجوال',
            value: '${d?['phone'] ?? profile?.phone ?? '—'}',
          ),
          const SizedBox(height: PortalTokens.sm),
          Text('القراءة السابقة', style: Theme.of(context).textTheme.bodySmall),
          PortalNumber(
            d == null ? '—' : formatFixed(d['previousMilli'] as int, 3),
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: PortalTokens.md),
          Wrap(
            spacing: PortalTokens.sm,
            runSpacing: PortalTokens.sm,
            children: [
              PortalStatusChip(
                label: d == null
                    ? 'لا يوجد سجل عداد بعد'
                    : workerName ?? 'صاحب المولد / قارئ مسند',
                tone: PortalTone.stopped,
                icon: Icons.badge_outlined,
              ),
              PortalStatusChip(
                label: linked || profile != null ? 'حساب تطبيق' : 'مشترك يدوي',
                tone: linked ? PortalTone.success : PortalTone.stopped,
                icon: Icons.person_outline,
              ),
              PortalStatusChip(
                label: active ? 'نشط' : 'موقوف',
                tone: active ? PortalTone.success : PortalTone.stopped,
                icon: active
                    ? Icons.check_circle_outline
                    : Icons.pause_circle_outline,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _act(BuildContext context, WidgetRef ref, String action) async {
    final row = meter;
    final p = person;
    switch (action) {
      case 'qr':
        if (row == null) return;
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('رمز QR للعداد'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('$name · ${row.data['number']}'),
                QrImageView(
                  data: meterQrPayload(row.id),
                  size: 200,
                  backgroundColor: Colors.white,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('إغلاق'),
              ),
            ],
          ),
        );
      case 'reader':
        if (row == null) return;
        final uid = await chooseReader(context);
        if (uid != null && context.mounted) {
          await featureAction(
              context,
              () =>
                  ref.read(roundsRepositoryProvider).assignReader(row.id, uid));
        }
      case 'activation-email':
        if (row == null) return;
        final repo = ref.read(roundsRepositoryProvider);
        final saved = await showSubscriberActivationEmailSheet(
          context,
          subscriberName: name,
          save: (email) => repo.prepareNumericSubscription(row.id, email),
        );
        if (saved == true && context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم حفظ بريد التفعيل')),
          );
        }
      case 'edit':
        final canEditPhone =
            row != null && (row.data['userId'] as String? ?? '').isEmpty;
        final values = await featureForm(
          context,
          'تعديل بيانات المشترك',
          {
            'الاسم': name,
            if (canEditPhone) 'هاتف التواصل': row.data['phone'] as String,
            'الحي / العنوان': '${row?.data['address'] ?? p?.address ?? ''}',
            if (row != null) 'رقم الاشتراك': row.data['number'] as String,
          },
          numeric: {'رقم الاشتراك', 'هاتف التواصل'},
          optional: {'هاتف التواصل', 'الحي / العنوان'},
        );
        if (values == null || !context.mounted) return;
        await featureAction(context, () async {
          if (row != null) {
            await ref.read(roundsRepositoryProvider).editSubscriber(
                  row.id,
                  name: values['الاسم']!,
                  phone: values['هاتف التواصل'],
                  address: values['الحي / العنوان']!,
                  number: values['رقم الاشتراك']!,
                );
          } else if (p != null) {
            await FirebaseService().updateSubscriber(
              p.uid,
              name: values['الاسم']!,
              address: values['الحي / العنوان']!,
            );
          }
        });
      case 'details':
        if (p == null) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                SubscriberDetailsScreen(sub: p, onJumpToBill: onJumpToBill),
          ),
        );
      case 'status':
        if (p == null) return;
        final stop = p.subscriptionStatus == SubscriptionStatus.active;
        final reason = stop
            ? await requestRejectionReason(
                context,
                title: 'سبب إيقاف المشترك',
                actionLabel: 'تأكيد الإيقاف',
              )
            : '';
        if (reason == null || !context.mounted) return;
        await featureAction(
          context,
          () => FirebaseService().updateSubscriber(
            p.uid,
            status: stop ? 'inactive' : 'active',
            reason: reason,
          ),
        );
    }
  }
}
