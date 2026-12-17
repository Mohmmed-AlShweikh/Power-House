import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/bill_model.dart';
import '../../models/payment_model.dart';
import '../../services/firebase_service.dart';
import '../../theme/portal_tokens.dart';
import 'portal_components.dart';
import 'portal_keyboard.dart';
import 'portal_numeric_field.dart';

/// The legacy monthly bill contract only permits covering the whole bill.
class PaymentForm extends ConsumerWidget {
  final Bill bill;
  const PaymentForm({super.key, required this.bill});

  @override
  Widget build(BuildContext context, WidgetRef ref) => PaymentEntryForm(
        outstanding: bill.amount * 100,
        fullOnly: true,
        onSubmit: (payment) =>
            ref.read(firebaseServiceProvider).submitPayment(bill.id, payment),
      );
}

/// The amount in the request always comes from the user's input. The
/// preview is informational: the real balance only changes after approval.
class PaymentEntryForm extends StatefulWidget {
  const PaymentEntryForm({
    super.key,
    required this.outstanding,
    required this.onSubmit,
    this.fullOnly = false,
    this.ownerEntry = false,
  });

  final int outstanding;
  final Future<void> Function(PaymentRecord) onSubmit;
  final bool fullOnly, ownerEntry;

  @override
  State<PaymentEntryForm> createState() => _PaymentEntryFormState();
}

class _PaymentEntryFormState extends State<PaymentEntryForm> {
  final amount = TextEditingController();
  final reference = TextEditingController();
  DateTime date = DateUtils.dateOnly(DateTime.now());
  String? method, error;
  bool busy = false;

  @override
  void dispose() {
    amount.dispose();
    reference.dispose();
    super.dispose();
  }

  String _money(int minor) =>
      '₪${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';

  String? _amountError(int? minor) {
    if (minor == null || minor <= 0) return 'أدخل مبلغ الدفعة الفعلي';
    if (minor > widget.outstanding)
      return 'المبلغ أكبر من المتبقي على الفاتورة';
    if (widget.fullOnly && minor != widget.outstanding) {
      return 'الفاتورة الشهرية تتطلب المبلغ الكامل';
    }
    return null;
  }

  Future<void> submit() async {
    if (busy) return;
    final minor = parsePaymentMinor(amount.text);
    final transactionReference = reference.text.trim();
    final errorMessage = _amountError(minor) ??
        (method == null ? 'اختر طريقة الدفع' : null) ??
        (transactionReference.isEmpty || transactionReference.length > 80
            ? 'أدخل الرقم المرجعي للدفع'
            : null);
    if (errorMessage != null) {
      setState(() => error = errorMessage);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.onSubmit(PaymentRecord(
        amountMinor: minor!,
        date: DateTime.utc(date.year, date.month, date.day)
            .millisecondsSinceEpoch,
        reference: transactionReference,
        method: method!,
      ));
      if (mounted) {
        completePortalSave(context,
            result: true, message: 'تم إرسال الدفعة للمراجعة');
      }
    } catch (_) {
      if (mounted) {
        setState(() => error =
            'تعذّر إرسال السجل. تحقق من الاتصال وحالة الفاتورة ثم حاول مجدداً.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final minor = parsePaymentMinor(amount.text);
    final preview =
        _amountError(minor) == null ? widget.outstanding - minor! : null;
    final methods =
        widget.ownerEntry ? paymentMethods : subscriberPaymentMethods;
    return Padding(
      padding: PortalTokens.pagePadding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
              child: Text('تسجيل دفعة',
                  style: Theme.of(context).textTheme.titleLarge),
            ),
            IconButton(
              tooltip: 'إغلاق',
              onPressed: busy ? null : () => Navigator.pop(context),
              icon: const Icon(Icons.close),
            )
          ]),
          const Text(
              'أدخل بيانات الدفع للمراجعة. تسجيل الدفعة لا يعني اعتمادها أو تحصيلها إلكترونياً.'),
          if (widget.fullOnly)
            const Text('الفاتورة الشهرية تتطلب إدخال المبلغ الكامل.'),
          const SizedBox(height: PortalTokens.md),
          PortalLabelValue(
              label: 'المتبقي الآن', value: _money(widget.outstanding)),
          const SizedBox(height: PortalTokens.md),
          PortalNumericField(
            key: const ValueKey('payment-amount'),
            controller: amount,
            enabled: !busy,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() => error = null),
            decoration: const InputDecoration(labelText: 'المبلغ المدفوع (₪)'),
          ),
          if (preview != null) ...[
            const SizedBox(height: PortalTokens.sm),
            PortalLabelValue(
              label: 'المتبقي بعد اعتماد الدفعة',
              value: _money(preview),
            ),
          ],
          const SizedBox(height: PortalTokens.lg),
          OutlinedButton.icon(
            onPressed: busy
                ? null
                : () async {
                    final selected = await showDatePicker(
                      context: context,
                      initialDate: date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime.now(),
                    );
                    if (selected != null && mounted)
                      setState(() => date = selected);
                  },
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text('تاريخ الدفع: ${date.year}/${date.month}/${date.day}'),
          ),
          const SizedBox(height: PortalTokens.lg),
          DropdownButtonFormField<String>(
            key: const ValueKey('payment-method'),
            initialValue: method,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'طريقة الدفع'),
            items: [
              for (final entry in methods.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value))
            ],
            onChanged: busy
                ? null
                : (value) => setState(() {
                      method = value;
                      error = null;
                    }),
          ),
          const SizedBox(height: PortalTokens.lg),
          TextField(
            key: const ValueKey('payment-reference'),
            controller: reference,
            enabled: !busy,
            maxLength: 80,
            keyboardType: TextInputType.text,
            decoration: const InputDecoration(labelText: 'الرقم المرجعي'),
          ),
          if (error != null) PortalErrorState(error!),
          PortalActionButton(
              label: 'إرسال للمراجعة', busy: busy, onPressed: submit),
        ],
      ),
    );
  }
}
