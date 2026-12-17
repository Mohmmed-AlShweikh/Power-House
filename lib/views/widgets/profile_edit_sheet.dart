import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:generator_portal/views/widgets/portal_numeric_field.dart';
import '../../services/contact_fields.dart';
import '../../services/credential_service.dart';
import '../../services/operation_errors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../../theme/portal_tokens.dart';
import 'portal_keyboard.dart';
import 'portal_button_progress.dart';

class ProfileEditSheet extends ConsumerStatefulWidget {
  final String title;
  const ProfileEditSheet({super.key, this.title = 'تعديل البيانات'});
  @override
  ConsumerState<ProfileEditSheet> createState() => _ProfileEditSheetState();
}

class _ProfileEditSheetState extends ConsumerState<ProfileEditSheet> {
  late final name =
      TextEditingController(text: ref.read(authProvider).profile?.name ?? '');
  late final address = TextEditingController(
      text: ref.read(authProvider).profile?.address ?? '');
  late final phone =
      TextEditingController(text: ref.read(authProvider).profile?.phone ?? '');
  late final id = TextEditingController(
      text: ref.read(authProvider).profile?.idNumber ?? '');
  bool saving = false;
  String? error;
  String? errorCode;
  @override
  void dispose() {
    name.dispose();
    address.dispose();
    phone.dispose();
    id.dispose();
    super.dispose();
  }

  Future<void> save() async {
    if (saving) return;
    final issue = contactError(phone.text, id.text);
    final fullName = name.text.trim();
    final location = address.text.trim();
    final validation = issue ??
        (fullName.isEmpty
            ? 'أدخل الاسم'
            : fullName.runes.length > 120
                ? 'الاسم طويل؛ الحد الأقصى 120 حرفاً'
                : location.runes.length > 240
                    ? 'العنوان طويل؛ الحد الأقصى 240 حرفاً'
                    : null);
    if (validation != null) {
      setState(() {
        error = validation;
        errorCode = null;
      });
      return;
    }
    setState(() {
      saving = true;
      error = null;
      errorCode = null;
    });
    try {
      await ref.read(authProvider.notifier).updateProfile(
          name: fullName,
          address: location,
          phone: normalizeMobile(phone.text),
          idNumber: normalizeDigits(id.text).trim());
      if (mounted) completePortalSave(context, message: 'تم حفظ البيانات ✓');
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = failure is CredentialFailure
              ? failure.message
              : operationMessage(failure);
          errorCode = failure is FirebaseException ? failure.code : null;
        });
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
      padding: PortalTokens.pagePadding,
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                  child: Text(widget.title,
                      style: Theme.of(context).textTheme.titleLarge)),
              IconButton(
                  tooltip: 'إغلاق',
                  onPressed: saving ? null : () => Navigator.pop(context),
                  icon: const Icon(Icons.close))
            ]),
            for (final entry in [
              (name, 'الاسم الكامل', Icons.person_outline),
              (address, 'العنوان', Icons.location_on_outlined),
              (phone, 'رقم الجوال', Icons.phone_outlined),
              (id, 'رقم الهوية (اختياري وخاص)', Icons.badge_outlined)
            ])
              Padding(
                  padding: const EdgeInsets.only(top: PortalTokens.md),
                  child: PortalNumericField(
                      controller: entry.$1,
                      enabled: !saving,
                      selectAllOnFocus:
                          entry.$1 == phone || entry.$1 == id ? true : null,
                      keyboardType: entry.$1 == phone
                          ? TextInputType.phone
                          : entry.$1 == id
                              ? TextInputType.number
                              : TextInputType.text,
                      decoration: InputDecoration(
                          hintText: entry.$2, prefixIcon: Icon(entry.$3)))),
            const SizedBox(height: PortalTokens.xl),
            OutlinedButton.icon(
                onPressed: saving
                    ? null
                    : () {
                        final router = GoRouter.of(context);
                        completePortalSave(context);
                        router.go('/account-security');
                      },
                icon: const Icon(Icons.manage_accounts_outlined),
                label: const Text('تغيير كلمة المرور')),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: PortalTokens.sm),
                child: Semantics(
                  liveRegion: true,
                  child: Text(error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      )),
                ),
              ),
            if (errorCode != null)
              TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialog) => AlertDialog(
                    title: const Text('تفاصيل تقنية'),
                    content: SelectableText(
                      'code: $errorCode',
                      textDirection: TextDirection.ltr,
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialog),
                        child: const Text('إغلاق'),
                      ),
                    ],
                  ),
                ),
                child: const Text('تفاصيل تقنية'),
              ),
            const SizedBox(height: PortalTokens.lg),
            ElevatedButton(
                onPressed: saving ? null : save,
                child: saving
                    ? const PortalButtonProgress('جارٍ الحفظ…')
                    : const Text('حفظ التغييرات'))
          ]));
}

class ContactCompletionPrompt extends ConsumerWidget {
  const ContactCompletionPrompt({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(authProvider).profile?.phone.isNotEmpty != false) {
      return const SizedBox.shrink();
    }
    return Padding(
        padding: const EdgeInsets.only(bottom: PortalTokens.lg),
        child: Card(
            child: Padding(
                padding: PortalTokens.panelPadding,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                          'أكمل هاتف التواصل ليسهل الوصول إليك؛ يمكنك متابعة استخدام التطبيق.'),
                      TextButton(
                          onPressed: () => showPortalFormSheet(
                              context: context,
                              builder: (_) => const ProfileEditSheet()),
                          child: const Text('إكمال بيانات التواصل'))
                    ]))));
  }
}
