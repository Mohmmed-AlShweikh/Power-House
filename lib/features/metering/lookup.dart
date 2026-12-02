import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../theme/portal_tokens.dart';
import '../../views/widgets/portal_number.dart';
import '../billing_settings/models.dart';
import 'models.dart';
import 'providers.dart';
import 'screens.dart';

class MeterLookup extends ConsumerStatefulWidget {
  const MeterLookup({super.key});

  @override
  ConsumerState<MeterLookup> createState() => _MeterLookupState();
}

class _MeterLookupState extends ConsumerState<MeterLookup> {
  final input = TextEditingController();
  List<MeterAssignment> rows = [];
  String? message;
  bool busy = false;
  bool scanning = false;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> lookup({String? token}) async {
    if (busy) return;
    final search = input.text.trim();
    if (token == null && search.isEmpty) return;
    setState(() {
      busy = true;
      message = null;
      rows = [];
    });
    try {
      final repository = ref.read(meteringRepositoryProvider);
      final matches = token == null
          ? await repository.search(search)
          : [if (await repository.scan(token) case final row?) row];
      if (!mounted) return;
      if (matches.length == 1) {
        await open(matches.single);
      } else {
        setState(() {
          rows = matches;
          if (matches.isEmpty) {
            message = token == null
                ? 'لم يُعثر على مشترك ضمن عداداتك'
                : 'رمز QR غير معروف أو العداد غير مسند إليك';
          }
        });
      }
    } on FirebaseException catch (error) {
      if (mounted) {
        setState(() => message =
            token != null && error.code == 'permission-denied'
                ? 'رمز QR غير معروف أو العداد غير مسند إليك'
                : 'تعذّر البحث؛ تحقق من الاتصال والصلاحيات');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> open(MeterAssignment row) async {
    await context.push('/reader/subscriber/${Uri.encodeComponent(row.id)}');
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Row(children: [
          Expanded(
              child: TextField(
            controller: input,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => lookup(),
            decoration:
                const InputDecoration(labelText: 'الاسم أو رقم الاشتراك'),
          )),
          IconButton(
              onPressed: busy ? null : () => lookup(),
              tooltip: 'بحث',
              icon: const Icon(Icons.search)),
          IconButton(
            tooltip: 'مسح رمز QR',
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: busy || scanning
                ? null
                : () async {
                    setState(() => scanning = true);
                    final token = await Navigator.of(context).push<String>(
                      MaterialPageRoute(builder: (_) => const MeterScanner()),
                    );
                    if (!mounted) return;
                    setState(() => scanning = false);
                    if (token != null) await lookup(token: token);
                  },
          ),
        ]),
        if (busy) const LinearProgressIndicator(),
        if (message != null) Text(message!),
        for (final row in rows)
          ListTile(
              title: Text(row.name),
              subtitle: Text(row.number),
              onTap: busy ? null : () => open(row)),
      ]);
}

class MeterScanner extends StatefulWidget {
  const MeterScanner({super.key});
  @override
  State<MeterScanner> createState() => _MeterScannerState();
}

class _MeterScannerState extends State<MeterScanner> {
  bool detected = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('مسح رمز QR')),
        body: MobileScanner(
          onDetect: (capture) {
            if (detected) return;
            for (final barcode in capture.barcodes) {
              final token = barcode.rawValue;
              if (barcode.format != BarcodeFormat.qrCode ||
                  token == null ||
                  token.isEmpty) {
                continue;
              }
              detected = true;
              Navigator.of(context).pop(token);
              break;
            }
          },
          errorBuilder: (_, __, ___) => const Center(
              child: Text('تعذّر فتح الكاميرا. تحقق من إذن استخدامها.')),
        ),
      );
}

final _lookupRow = FutureProvider.autoDispose.family<MeterAssignment, String>(
  (ref, id) => ref.watch(meteringRepositoryProvider).assignment(id),
);
final _lookupBalance = FutureProvider.autoDispose.family<int, String>(
  (ref, id) => ref.watch(meteringRepositoryProvider).balance(id),
);

class MeterSubscriberScreen extends ConsumerWidget {
  const MeterSubscriberScreen(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        appBar: AppBar(title: const Text('قراءة المشترك')),
        body: ref.watch(_lookupRow(id)).when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, __) => const Center(
                  child: Text('العداد غير متاح في الجولة الحالية')),
              data: (row) =>
                  ListView(padding: PortalTokens.pagePadding, children: [
                ref.watch(_lookupBalance(row.subscriberId)).when(
                      loading: () => const Text('جارٍ تحميل الرصيد السابق…'),
                      error: (_, __) => const Text('تعذّر تحميل الرصيد السابق'),
                      data: (amount) => PortalNumber(
                          'الرصيد السابق: ${formatFixed(amount, 2)} ₪'),
                    ),
                MeterEntry(row: row, single: true),
              ]),
            ),
      );
}
