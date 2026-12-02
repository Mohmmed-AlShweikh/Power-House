import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../models/user_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/enrollment_provider.dart';
import '../../providers/tenant_provider.dart';
import '../../theme/portal_tokens.dart';
import '../../views/widgets/portal_components.dart';
import '../metering/lookup.dart';

final subscriptionFunctionsProvider =
    Provider((ref) => FirebaseFunctions.instance);

final subscriptionLinkProvider =
    StreamProvider.autoDispose.family<String?, String>(
  (ref, uid) => ref
      .watch(firestoreProvider)
      .collection('billingLinks')
      .doc(uid)
      .snapshots()
      .map((doc) => doc.data()?['subscriberId'] as String?),
);

class LinkSubscriptionScreen extends ConsumerStatefulWidget {
  const LinkSubscriptionScreen({super.key, this.showEnrollmentOptions = false});
  final bool showEnrollmentOptions;

  @override
  ConsumerState<LinkSubscriptionScreen> createState() =>
      _LinkSubscriptionScreenState();
}

class _LinkSubscriptionScreenState
    extends ConsumerState<LinkSubscriptionScreen> {
  final number = TextEditingController();
  String? token;
  String? error;
  bool busy = false;
  bool scanning = false;

  @override
  void dispose() {
    number.dispose();
    super.dispose();
  }

  Future<void> scan() async {
    if (scanning) return;
    setState(() => scanning = true);
    final scanned = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const MeterScanner()),
    );
    if (!mounted) return;
    setState(() {
      scanning = false;
      if (scanned != null) {
        token = scanned;
        error = null;
      }
    });
  }

  Future<void> claim() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref
          .read(subscriptionFunctionsProvider)
          .httpsCallable('claimSubscription')
          .call({
        'token': token,
        'subscriptionNumber': number.text.trim(),
      });
      if (mounted) {
        await ref.read(authProvider.notifier).reloadProfile();
        if (mounted) context.go('/consumer');
      }
    } catch (_) {
      if (mounted) {
        setState(() =>
            error = 'تعذّر إتمام العملية. تحقق من البيانات وحاول لاحقًا.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PortalPage(
        title: 'ربط اشتراكي',
        subtitle: 'امسح ملصق عدّادك ثم أدخل رقم الاشتراك المطبوع تحته.',
        reserveNavigation: false,
        children: [
          PortalLabelValue(
            label: 'البريد الإلكتروني',
            value: ref.watch(authProvider).user?.email ?? '—',
          ),
          const SizedBox(height: PortalTokens.lg),
          OutlinedButton.icon(
            onPressed: busy || scanning ? null : scan,
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(token == null ? 'مسح رمز QR' : 'إعادة مسح الرمز'),
          ),
          const SizedBox(height: PortalTokens.lg),
          PortalInput(label: 'رقم الاشتراك', controller: number),
          if (error != null) PortalErrorState(error!),
          const SizedBox(height: PortalTokens.lg),
          PortalActionButton(
              label: 'ربط الاشتراك',
              busy: busy,
              onPressed: token == null ? null : claim),
          if (widget.showEnrollmentOptions) ...[
            TextButton(
              onPressed: busy
                  ? null
                  : () => ref.read(enrollmentRoleProvider.notifier).state =
                      UserRole.admin,
              child: const Text('التسجيل كصاحب مولّد'),
            ),
            TextButton(
              onPressed: busy ? null : () => context.push('/reader-join'),
              child: const Text('لدي رمز دعوة عامل عدادات'),
            ),
          ],
          TextButton(
            onPressed:
                busy ? null : () => ref.read(authProvider.notifier).signOut(),
            child: const Text('تسجيل الخروج'),
          ),
        ],
      );
}

Future<void> confirmSubscriptionUnlink(
    BuildContext context, WidgetRef ref, String subscriberId) async {
  final functions = ref.read(subscriptionFunctionsProvider);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: const Text('فك ربط الاشتراك'),
      content: const Text(
          'سيفقد الحساب الحالي الوصول إلى الاشتراك، وسيصبح الملصق قابلاً للربط من جديد.'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('إلغاء')),
        TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('فك الربط')),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  try {
    await functions
        .httpsCallable('unlinkSubscription')
        .call({'subscriberId': subscriberId});
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('تم فك الربط')));
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذّر فك الربط. حاول لاحقًا.')));
    }
  }
}
