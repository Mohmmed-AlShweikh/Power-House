import 'package:cloud_firestore/cloud_firestore.dart';
import '../../widgets/payment_form.dart';
import '../../widgets/portal_number.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../models/bill_model.dart';
import '../../../models/payment_model.dart';
import '../../../features/billing_settings/models.dart';
import '../../../features/rounds/models.dart';
import '../../../features/rounds/providers.dart';
import '../../../features/rounds/screens.dart';
import '../../widgets/payment_details.dart';
import '../../../providers/data_provider.dart';
import '../../../providers/auth_provider.dart';
import '../../../theme/portal_tokens.dart';
import '../../widgets/portal_components.dart';
import '../../widgets/portal_keyboard.dart';
import '../../widgets/notification_bell.dart';

class BillsTab extends ConsumerWidget {
  const BillsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final profile = auth.profile;
    final uid = profile?.uid ?? '';
    final billsAsync = ref.watch(billsProvider(uid));
    final roundsAsync = auth.user == null
        ? const AsyncData(<CycleBill>[])
        : ref.watch(publishedCycleBillsProvider);
    final AsyncValue<QuerySnapshot<Map<String, dynamic>>?> paymentsAsync =
        auth.user == null
            ? const AsyncData(null)
            : ref.watch(cyclePaymentsProvider);
    final rounds = roundsAsync.valueOrNull ?? <CycleBill>[];
    final manual = manualBillsWithoutCycleDuplicates(
      billsAsync.valueOrNull ?? <Bill>[],
      rounds,
    );
    final actionable = manual.where(
      (b) => b.status == BillStatus.pending || b.status == BillStatus.rejected,
    );
    final entries = <({DateTime date, Widget card})>[
      for (final b in manual)
        (date: b.createdAt, card: _BillCard(bill: b, uid: uid)),
      for (final b in rounds) (date: b.date, card: _RoundInvoiceCard(bill: b)),
    ]..sort((a, b) => b.date.compareTo(a.date));
    final payments = <({int date, Widget card})>[
      for (final bill in manual)
        if (bill.payment case final PaymentRecord payment)
          (
            date: payment.date,
            card: _PaymentCard(
              label: '${bill.month} ${bill.year}',
              state: switch (bill.status) {
                BillStatus.paid => 'معتمدة',
                BillStatus.rejected => 'مرفوضة',
                _ => 'قيد المراجعة',
              },
              record: payment,
            ),
          ),
      for (final doc in paymentsAsync.valueOrNull?.docs ?? [])
        if (rounds.any((b) => b.id == doc.data()['billId']))
          (
            date: doc.data()['date'] as int? ?? 0,
            card: _PaymentCard(
              label: 'دفعة فاتورة جولة',
              state: const {
                    'approved': 'معتمدة',
                    'rejected': 'مرفوضة',
                    'reversed': 'معكوسة',
                  }[doc.data()['status']] ??
                  'قيد المراجعة',
              record: PaymentRecord(
                amountMinor: doc.data()['amountAgorot'] as int? ?? 0,
                date: doc.data()['date'] as int? ?? 0,
                method: doc.data()['method'] as String? ?? '',
                reference: doc.data()['reference'] as String? ?? '',
              ),
            ),
          ),
    ]..sort((a, b) => b.date.compareTo(a.date));
    final loading = billsAsync.isLoading || roundsAsync.isLoading;
    return PortalPage(
      title: 'الفواتير',
      subtitle: 'الفواتير وسجلات الدفع',
      actions: const [NotificationBell()],
      children: [
        if (actionable.isNotEmpty)
          _PendingBanner(bill: actionable.first, uid: uid)
        else if (billsAsync.isLoading)
          const _PendingBannerSkeleton(),
        const PortalSection('سجل الفواتير'),
        if (billsAsync.hasError || roundsAsync.hasError)
          TextButton(
            onPressed: () {
              ref.invalidate(billsProvider(uid));
              ref.invalidate(cycleBillsProvider);
            },
            child: const Text('تعذّر تحميل بعض الفواتير، أعد المحاولة'),
          ),
        if (entries.isEmpty && loading)
          const Center(child: CircularProgressIndicator())
        else if (entries.isEmpty &&
            !billsAsync.hasError &&
            !roundsAsync.hasError)
          const _EmptyBills(),
        for (final item in entries)
          Padding(
            padding: const EdgeInsets.only(bottom: PortalTokens.md),
            child: item.card,
          ),
        const PortalSection('سجل الدفعات'),
        if (paymentsAsync.hasError)
          TextButton(
            onPressed: () => ref.invalidate(cyclePaymentsProvider),
            child: const Text('تعذّر تحميل دفعات الجولات، أعد المحاولة'),
          )
        else if (payments.isEmpty && (paymentsAsync.isLoading || loading))
          const Center(child: CircularProgressIndicator())
        else if (payments.isEmpty)
          const PortalEmptyState(
            'لا توجد دفعات مسجلة بعد',
            icon: Icons.payments_outlined,
          ),
        for (final item in payments)
          Padding(
            padding: const EdgeInsets.only(bottom: PortalTokens.md),
            child: item.card,
          ),
      ],
    );
  }
}

// ── Pending Banner ─────────────────────────────────────────────────────────────

class _PendingBanner extends StatelessWidget {
  final Bill bill;
  final String uid;
  const _PendingBanner({required this.bill, required this.uid});

  @override
  Widget build(BuildContext context) {
    final isRejected = bill.status == BillStatus.rejected;
    final tone = isRejected ? PortalTone.danger : PortalTone.warning;
    final (ink, fill) = tone.colors(context);
    return PortalPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                isRejected ? Icons.cancel_outlined : Icons.receipt_long,
                color: ink,
              ),
              const SizedBox(width: PortalTokens.md),
              Expanded(
                child: PortalNumber(
                  isRejected
                      ? 'تم رفض سجل دفع ${bill.month} ${bill.year}'
                      : 'فاتورة ${bill.month} ${bill.year} غير مدفوعة',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: PortalTokens.md),
          DecoratedBox(
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(PortalTokens.radiusSmall),
            ),
            child: Padding(
              padding: PortalTokens.panelPadding,
              child: isRejected
                  ? Text(
                      'راجع سبب الرفض وصحح بيانات الدفع',
                      style: Theme.of(
                        context,
                      ).textTheme.bodyMedium?.copyWith(color: ink),
                    )
                  : PortalLabelValue(
                      label: 'المبلغ المستحق',
                      value: '₪${bill.amount}',
                      ink: ink,
                      prominent: true,
                    ),
            ),
          ),
          const SizedBox(height: PortalTokens.lg),
          ElevatedButton.icon(
            onPressed: () {
              showPortalFormSheet(
                context: context,
                isScrollControlled: true,
                builder: (_) => PaymentForm(bill: bill),
              );
            },
            icon: const Icon(Icons.upload_file_outlined),
            label: Text(isRejected ? 'إعادة إرسال' : 'تسجيل دفعة'),
          ),
        ],
      ),
    );
  }
}

class _PendingBannerSkeleton extends StatelessWidget {
  const _PendingBannerSkeleton();
  @override
  Widget build(BuildContext context) => const PortalPanel(
        child: Padding(
          padding: PortalTokens.pagePadding,
          child: Center(child: CircularProgressIndicator()),
        ),
      );
}

// ── Bill Card ─────────────────────────────────────────────────────────────────

class _EmptyBills extends StatelessWidget {
  const _EmptyBills();
  @override
  Widget build(BuildContext context) => const PortalEmptyState(
        'لا توجد فواتير بعد',
        icon: Icons.receipt_long_outlined,
      );
}

class _BillCard extends StatelessWidget {
  final Bill bill;
  final String uid;
  const _BillCard({required this.bill, required this.uid});
  @override
  Widget build(BuildContext context) {
    final isPaid = bill.status == BillStatus.paid;
    final isPendingReview = bill.status == BillStatus.pendingReview;
    final isPending = bill.status == BillStatus.pending;
    final isRejected = bill.status == BillStatus.rejected;
    final canUpload = isPending || isRejected;
    final statusTone = isPaid
        ? PortalTone.success
        : isPendingReview
            ? PortalTone.warning
            : PortalTone.danger;
    String statusLabel = isPaid
        ? 'مدفوعة'
        : isPendingReview
            ? 'بانتظار المراجعة'
            : isRejected
                ? 'مرفوضة'
                : 'غير مدفوعة';
    return PortalInvoiceRow(
      title: '${bill.month} ${bill.year}',
      amount: '₪${bill.amount}',
      status: statusLabel,
      tone: statusTone,
      icon: isPaid
          ? Icons.check_circle_outline
          : isPendingReview
              ? Icons.pending_outlined
              : isRejected
                  ? Icons.cancel_outlined
                  : Icons.error_outline,
      note: isRejected
          ? (bill.reviewReason.isNotEmpty
              ? bill.reviewReason
              : 'اضغط لتصحيح بيانات الدفع')
          : null,
      onTap: canUpload
          ? () => showPortalFormSheet(
                context: context,
                isScrollControlled: true,
                builder: (_) => PaymentForm(bill: bill),
              )
          : null,
    );
  }
}

class _RoundInvoiceCard extends ConsumerWidget {
  const _RoundInvoiceCard({required this.bill});
  final CycleBill bill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final due = bill.outstanding > 0;
    final review = (bill.data['pendingPaymentId'] as String? ?? '').isNotEmpty;
    final date = bill.date.toIso8601String().split('T').first;
    return PortalInvoiceRow(
      title: 'فاتورة جولة $date',
      amount: '₪${formatFixed(bill.amount, 2)}',
      status: review ? 'دفعة قيد المراجعة' : bill.status,
      tone: due ? PortalTone.warning : PortalTone.success,
      icon: due ? Icons.receipt_long_outlined : Icons.check_circle_outline,
      note:
          'المدفوع ₪${formatFixed(bill.paid, 2)} · المتبقي ₪${formatFixed(bill.outstanding, 2)}',
      onTap: due && !review
          ? () => const CycleStatementScreen().pay(context, ref, bill, false)
          : null,
    );
  }
}

class _PaymentCard extends StatelessWidget {
  const _PaymentCard({
    required this.label,
    required this.state,
    required this.record,
  });
  final String label, state;
  final PaymentRecord record;

  @override
  Widget build(BuildContext context) => PortalPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('$label · $state',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: PortalTokens.sm),
            PaymentDetails(payment: record),
          ],
        ),
      );
}
