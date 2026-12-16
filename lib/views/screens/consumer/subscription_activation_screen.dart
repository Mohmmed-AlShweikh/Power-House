import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../features/rounds/subscription_activation.dart';
import '../../../providers/auth_provider.dart';
import '../../../theme/portal_tokens.dart';
import '../../widgets/portal_components.dart';

class SubscriptionActivationScreen extends ConsumerStatefulWidget {
  const SubscriptionActivationScreen({super.key});

  @override
  ConsumerState<SubscriptionActivationScreen> createState() =>
      _SubscriptionActivationScreenState();
}

class _SubscriptionActivationScreenState
    extends ConsumerState<SubscriptionActivationScreen> {
  final number = TextEditingController();
  bool busy = false;
  bool waiting = false;
  String? error;

  @override
  void dispose() {
    number.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    if (number.text.trim().isEmpty) {
      setState(() => error = 'أدخل رقم الاشتراك الخاص بك');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await ref
          .read(subscriptionActivationRepositoryProvider)
          .claim(number.text);
      if (!mounted) return;
      switch (result) {
        case SubscriptionActivationResult.linked:
          number.clear();
          ref.invalidate(myBillingLinkProvider);
        case SubscriptionActivationResult.waiting:
          setState(() => waiting = true);
        case SubscriptionActivationResult.notPrivate:
          setState(
            () =>
                error = 'تأكد من نسخ رقم الاشتراك الخاص كاملاً من صاحب المولد.',
          );
      }
    } catch (_) {
      if (mounted)
        setState(
          () => error = 'تعذّر التحقق الآن. تأكد من الاتصال وأعد المحاولة.',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PortalPage(
    title: waiting ? 'اشتراكك بانتظار التفعيل' : 'تفعيل الاشتراك',
    subtitle: 'أدخل رقم الاشتراك الخاص الذي استلمته من صاحب المولد.',
    reserveNavigation: false,
    children: [
      TextField(
        key: const ValueKey('private-subscription-number'),
        controller: number,
        enabled: !busy,
        keyboardType: TextInputType.visiblePassword,
        textDirection: TextDirection.ltr,
        textCapitalization: TextCapitalization.characters,
        autocorrect: false,
        enableSuggestions: false,
        obscureText: true,
        decoration: const InputDecoration(labelText: 'رقم الاشتراك'),
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => submit(),
      ),
      const SizedBox(height: PortalTokens.md),
      if (waiting)
        const PortalPanel(
          child: Text(
            'لم يكتمل التفعيل. تأكد من الرقم، أو اطلب من صاحب المولد التأكد من إضافة اشتراكك. لا تحتاج إلى التسجيل من جديد.',
          ),
        ),
      if (error != null) PortalErrorState(error!),
      const SizedBox(height: PortalTokens.md),
      PortalActionButton(
        label: waiting ? 'إعادة المحاولة' : 'تفعيل الاشتراك',
        busy: busy,
        onPressed: submit,
      ),
      TextButton(
        onPressed: busy
            ? null
            : () => ref.read(authProvider.notifier).signOut(),
        child: const Text('تسجيل الخروج'),
      ),
    ],
  );
}
