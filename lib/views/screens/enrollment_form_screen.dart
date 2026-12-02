import '../../services/contact_fields.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';
import '../../services/credential_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/user_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/enrollment_provider.dart';
import '../../features/subscriptions/screen.dart';
import '../../theme/portal_tokens.dart';
import '../widgets/portal_components.dart';

class EnrollmentFormScreen extends ConsumerStatefulWidget {
  const EnrollmentFormScreen({super.key});
  @override
  ConsumerState<EnrollmentFormScreen> createState() =>
      _EnrollmentFormScreenState();
}

class _EnrollmentFormScreenState extends ConsumerState<EnrollmentFormScreen> {
  final name = TextEditingController(), sector = TextEditingController();
  final contactPhone = TextEditingController();
  final nationalId = TextEditingController();
  String? error;
  bool busy = false;
  @override
  void dispose() {
    name.dispose();
    sector.dispose();
    contactPhone.dispose();
    nationalId.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    final issue =
        contactError(contactPhone.text, nationalId.text, requiredPhone: true);
    if (issue != null) {
      setState(() => error = issue);
      return;
    }

    if (name.text.trim().isEmpty || sector.text.trim().isEmpty) {
      setState(() => error = 'أكمل اسم المولد والقطاع');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final flow = ref.read(credentialFlowProvider.notifier);
    flow.state = true;
    try {
      final auth = ref.read(authProvider.notifier);
      await auth.enrollOwner(name.text.trim(), sector.text.trim(),
          phone: normalizeMobile(contactPhone.text),
          idNumber: normalizeDigits(nationalId.text).trim());
    } catch (e) {
      if (mounted) {
        setState(() => error = credentialError(e));
      }
    } finally {
      flow.state = false;
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(enrollmentRoleProvider) == UserRole.admin;
    if (!owner) {
      return const LinkSubscriptionScreen(showEnrollmentOptions: true);
    }
    return PortalPage(
        title: 'تسجيل المولد',
        subtitle: 'إكمال طلب التسجيل',
        reserveNavigation: false,
        children: [
          PortalLabelValue(
              label: 'البريد الإلكتروني',
              value: ref.watch(authProvider).user?.email ?? '—'),
          const SizedBox(height: PortalTokens.lg),
          PortalInput(label: 'اسم المولد', controller: name),
          const SizedBox(height: PortalTokens.lg),
          PortalInput(
              label: 'هاتف التواصل (مطلوب)',
              controller: contactPhone,
              keyboardType: TextInputType.phone),
          const SizedBox(height: PortalTokens.lg),
          PortalInput(
              label: 'رقم الهوية (اختياري وخاص)',
              controller: nationalId,
              keyboardType: TextInputType.number),
          const SizedBox(height: PortalTokens.lg),
          PortalInput(label: 'القطاع / الحي', controller: sector),
          TextButton(
              onPressed: () => context.push('/reader-join'),
              child: const Text('لدي رمز دعوة عامل عدادات')),
          const SizedBox(height: PortalTokens.xl),
          if (error != null) PortalErrorState(error!),
          PortalActionButton(
              label: 'تقديم الطلب', busy: busy, onPressed: submit),
          TextButton(
              onPressed: busy
                  ? null
                  : () => ref.read(enrollmentRoleProvider.notifier).state =
                      UserRole.consumer,
              child: const Text('ربط اشتراك')),
          TextButton(
              onPressed:
                  busy ? null : () => ref.read(authProvider.notifier).signOut(),
              child: const Text('تسجيل الخروج')),
        ]);
  }
}
