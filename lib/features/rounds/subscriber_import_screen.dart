import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/portal_tokens.dart';
import 'providers.dart';
import 'selectors.dart';
import 'subscriber_files.dart';

class SubscriberImportScreen extends ConsumerStatefulWidget {
  const SubscriberImportScreen({super.key});

  @override
  ConsumerState<SubscriberImportScreen> createState() =>
      _SubscriberImportScreenState();
}

class _SubscriberImportScreenState
    extends ConsumerState<SubscriberImportScreen> {
  List<SubscriberImportRow> rows = [];
  Set<String> existing = {};
  String? message;
  bool busy = false;
  int saved = 0;
  int activeCount = 0;
  String readerUid = '';

  Future<void> pick() async {
    setState(() {
      busy = true;
      message = null;
      rows = [];
      saved = 0;
    });

    try {
      final file = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx'],
        withData: true,
      );
      final bytes = file?.files.single.bytes;
      if (bytes == null || !mounted) return;
      final parsed = await compute(readSubscriberWorkbook, bytes);
      final state =
          await ref.read(roundsRepositoryProvider).subscriberImportState();
      if (!mounted) return;
      setState(() {
        rows = parsed;
        existing = state.numbers;
        activeCount = state.activeCount;
      });
    } on FormatException catch (error) {
      if (mounted) setState(() => message = error.message.toString());
    } catch (_) {
      if (mounted) {
        setState(() => message =
            'تعذر فتح الملف أو تحميل المشتركين. تحقق من الاتصال وصيغة الملف.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> importRows() async {
    setState(() {
      busy = true;
      message = null;
    });
    final repository = ref.read(roundsRepositoryProvider);
    SubscriberImportRow? current;
    try {
      final state = await repository.subscriberImportState();
      existing = state.numbers;
      activeCount = state.activeCount;
      final pending =
          rows.where((row) => !existing.contains(row.number)).toList();
      if (activeCount + pending.length > 1000) {
        throw const FormatException(
            'عدد المشتركين النشطين بعد الاستيراد يتجاوز حد الجولة البالغ 1000.');
      }
      for (var start = 0; start < pending.length; start += 8) {
        if (!mounted) return;
        await Future.wait(pending.skip(start).take(8).map((row) async {
          try {
            await repository.addSubscriber(
              name: row.name,
              phone: row.phone,
              address: '',
              number: row.number,
              startingMilli: row.previousMilli,
              bulkImport: true,
              readerUid: readerUid,
            );
          } catch (_) {
            current ??= row;
            rethrow;
          }
          if (!mounted) return;
          setState(() {
            saved++;
            activeCount++;
            existing.add(row.number);
          });
        }));
      }
      if (mounted) setState(() => message = 'تم حفظ $saved مشترك من هذا الملف');
    } on FormatException catch (error) {
      if (mounted) setState(() => message = error.message.toString());
    } catch (_) {
      if (mounted) {
        final line = current?.line;
        setState(() => message =
            'توقف الحفظ${line == null ? '' : ' عند الصف $line'}. تحقق من الاتصال ثم أعد المحاولة لاستكمال الصفوف المتبقية.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = rows.where((row) => !existing.contains(row.number)).length;
    final exceedsRoundLimit = activeCount + pending > 1000;
    return Scaffold(
      appBar: AppBar(title: const Text('استيراد مشتركين من Excel')),
      body: Column(children: [
        Padding(
          padding: PortalTokens.pagePadding,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(
                'عناوين الأعمدة: ${subscriberHeaders.join('، ')}. احفظ أرقام الهاتف والاشتراك كنص لإبقاء الأصفار في بدايتها.'),
            OutlinedButton(
                onPressed: busy ? null : pick,
                child: const Text('اختيار ملف Excel')),
            if (rows.isNotEmpty) ...[
              TextButton.icon(
                onPressed: busy || saved > 0
                    ? null
                    : () async {
                        final uid = await chooseReader(context);
                        if (mounted && uid != null) {
                          setState(() => readerUid = uid);
                        }
                      },
                icon: const Icon(Icons.badge_outlined),
                label: Text(readerUid.isEmpty
                    ? 'إسناد الدفعة لقارئ (الافتراضي: صاحب المولد)'
                    : 'تم اختيار قارئ للدفعة — تغيير'),
              ),
              FilledButton(
                onPressed: busy || pending == 0 || exceedsRoundLimit
                    ? null
                    : importRows,
                child: Text('حفظ $pending مشترك'),
              ),
            ],
            if (exceedsRoundLimit)
              Text(
                  'يمكن إضافة ${1000 - activeCount} مشترك ضمن حد الجولة الحالية.'),
            if (busy) const LinearProgressIndicator(),
            if (saved > 0) Text('تم حفظ $saved مشترك'),
          ]),
        ),
        Expanded(
          child: rows.isEmpty
              ? ListView(padding: PortalTokens.pagePadding, children: [
                  if (message != null) Text(message!),
                ])
              : ListView.builder(
                  itemCount: rows.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Padding(
                        padding: PortalTokens.pagePadding,
                        child: Text(
                            message ?? '${rows.length - pending} محفوظ مسبقاً'),
                      );
                    }
                    final row = rows[index - 1];
                    return ListTile(
                      title: Text(row.name),
                      subtitle: Text('${row.number} • ${row.phone}'),
                      trailing: existing.contains(row.number)
                          ? const Text('محفوظ')
                          : null,
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
