import 'package:flutter/material.dart';

import '../../theme/portal_tokens.dart';
import '../../views/widgets/portal_components.dart';

Future<bool?> showSubscriberActivationEmailSheet(
  BuildContext context, {
  required String subscriberName,
  required Future<void> Function(String) save,
}) => showDialog<bool>(
  context: context,
  builder: (_) =>
      _ActivationEmailDialog(subscriberName: subscriberName, save: save),
);

class _ActivationEmailDialog extends StatefulWidget {
  const _ActivationEmailDialog({
    required this.subscriberName,
    required this.save,
  });
  final String subscriberName;
  final Future<void> Function(String) save;

  @override
  State<_ActivationEmailDialog> createState() => _ActivationEmailDialogState();
}

class _ActivationEmailDialogState extends State<_ActivationEmailDialog> {
  final email = TextEditingController();
  String? error;
  bool busy = false;

  @override
  void dispose() {
    email.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.save(email.text);
      if (mounted) Navigator.of(context).pop(true);
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } on StateError catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = 'تعذّر حفظ البريد. أعد المحاولة.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('تحديد بريد التفعيل'),
    scrollable: true,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'أدخل البريد الذي سيؤكّده ${widget.subscriberName} عند التسجيل. سيكتب المشترك رقم اشتراكه فقط عند التفعيل.',
        ),
        const SizedBox(height: PortalTokens.md),
        TextField(
          controller: email,
          enabled: !busy,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
          autofillHints: const [AutofillHints.email],
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            labelText: 'بريد المشترك',
            errorText: error,
          ),
          onSubmitted: (_) => submit(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.of(context).pop(),
        child: const Text('إلغاء'),
      ),
      PortalActionButton(
        label: busy ? 'جارٍ الحفظ…' : 'حفظ',
        busy: busy,
        onPressed: submit,
      ),
    ],
  );
}
