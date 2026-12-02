import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../providers/tenant_provider.dart';
import '../../theme/portal_tokens.dart';
import '../../views/widgets/portal_components.dart';
import 'import.dart';

class SubscriberImportScreen extends ConsumerStatefulWidget {
  const SubscriberImportScreen({super.key});

  @override
  ConsumerState<SubscriberImportScreen> createState() =>
      _SubscriberImportScreenState();
}

class _SubscriberImportScreenState
    extends ConsumerState<SubscriberImportScreen> {
  String? generatorId;
  bool busy = false;
  SubscriberImportResult? result;
  String? error;

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(firestoreProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('استيراد المشتركين')),
      body: FutureBuilder(
        future: _generators ??= db.collection('generators').get(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('تعذّر تحميل المولدات'));
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final generators = {
            for (final doc in snapshot.data!.docs) doc.id: doc.data()
          };
          return ListView(padding: PortalTokens.pagePadding, children: [
            DropdownButtonFormField<String>(
              initialValue: generatorId,
              decoration: const InputDecoration(labelText: 'المولّد'),
              items: [
                for (final entry in generators.entries)
                  DropdownMenuItem(
                      value: entry.key,
                      child: Text(entry.value['name'] as String? ?? entry.key)),
              ],
              onChanged: busy
                  ? null
                  : (value) => setState(() {
                        generatorId = value;
                        result = null;
                        error = null;
                      }),
            ),
            const SizedBox(height: 16),
            const Text(
                'اختر ملف CSV بترميز UTF-8 أو Excel بصيغة XLSX. عناوين الأعمدة: name و subscriptionNumber. اكتب أرقام الاشتراك التي تبدأ بصفر كنص في Excel.'),
            const Text(
                'تبدأ قراءة المشترك المستورد من صفر. اضبط قراءة البداية قبل فتح الجولة للعدادات المستخدمة.'),
            const SizedBox(height: 16),
            PortalActionButton(
              label: busy ? 'جارٍ الاستيراد…' : 'اختيار الملف واستيراده',
              onPressed: busy || generatorId == null
                  ? null
                  : () => _run(
                        generatorId!,
                        generators[generatorId]?['ownerUid'] as String? ?? '',
                      ),
            ),
            if (generatorId case final id?)
              TextButton.icon(
                onPressed: busy
                    ? null
                    : () => showDialog<void>(
                          context: context,
                          builder: (_) => _SubscriberQrDialog(db, id),
                        ),
                icon: const Icon(Icons.qr_code),
                label: const Text('عرض رمز QR لمشترك'),
              ),
            if (error != null) Text(error!),
            if (result case final summary?) ...[
              Text(
                  'أضيف: ${summary.added} • تم التخطي: ${summary.skipped} • أخطاء: ${summary.errors.length}'),
              for (final message in summary.errors) Text(message),
            ]
          ]);
        },
      ),
    );
  }

  Future<QuerySnapshot<Map<String, dynamic>>>? _generators;

  Future<void> _run(String generator, String owner) async {
    final importer = SubscriberImport(ref.read(tenantStoreProvider));
    setState(() {
      busy = true;
      error = null;
      result = null;
    });
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'xlsx'],
        withData: true,
      );
      if (picked == null) return;
      final file = picked.files.single;
      final summary = await importer.run(generator, owner,
          subscriberRows(file.extension!.toLowerCase(), file.bytes!));
      if (mounted) setState(() => result = summary);
    } on FormatException catch (exception) {
      if (mounted) setState(() => error = exception.message);
    } catch (_) {
      if (mounted) setState(() => error = 'تعذّر استيراد الملف');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class _SubscriberQrDialog extends StatefulWidget {
  const _SubscriberQrDialog(this.db, this.generatorId);
  final FirebaseFirestore db;
  final String generatorId;

  @override
  State<_SubscriberQrDialog> createState() => _SubscriberQrDialogState();
}

class _SubscriberQrDialogState extends State<_SubscriberQrDialog> {
  final number = TextEditingController();
  String? token;
  String? message;
  bool busy = false;

  @override
  void dispose() {
    number.dispose();
    super.dispose();
  }

  Future<void> lookup() async {
    if (busy) return;
    final account = number.text.trim();
    if (account.isEmpty ||
        account.contains('/') ||
        account == '.' ||
        account == '..' ||
        account.length > 80 ||
        RegExp(r'^__.*__$').hasMatch(account)) {
      setState(() => message = 'أدخل رقم اشتراك صالحاً');
      return;
    }
    setState(() {
      busy = true;
      token = null;
      message = null;
    });
    try {
      final doc = await widget.db
          .collection('generators')
          .doc(widget.generatorId)
          .collection('consumers')
          .doc(account)
          .get();
      if (!mounted) return;
      setState(() {
        token = doc.data()?['qrToken'] as String?;
        if (token == null) message = 'لا يوجد رمز QR لهذا المشترك';
      });
    } catch (_) {
      if (mounted) setState(() => message = 'تعذّر تحميل الرمز');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('رمز QR للمشترك'),
        content: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: number,
                enabled: !busy,
                decoration: const InputDecoration(labelText: 'رقم الاشتراك'),
                onSubmitted: (_) => lookup()),
            if (message != null) Text(message!),
            if (token case final data?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: QrImageView(
                    data: data, size: 184, backgroundColor: Colors.white),
              ),
          ],
        )),
        actions: [
          TextButton(
              onPressed: busy ? null : lookup, child: const Text('عرض الرمز')),
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إغلاق')),
        ],
      );
}
