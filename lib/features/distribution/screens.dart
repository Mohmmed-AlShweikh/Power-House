import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../theme/portal_tokens.dart';
import '../../views/widgets/portal_components.dart';
import '../billing_shared/widgets.dart';
import '../rounds/providers.dart';
import 'providers.dart';
import 'models.dart';

class DistributionScreen extends ConsumerStatefulWidget {
  const DistributionScreen({super.key});
  @override
  ConsumerState<DistributionScreen> createState() => _DistributionScreenState();
}

class _DistributionScreenState extends ConsumerState<DistributionScreen> {
  bool busy = false;
  String? result;
  Future<void> send(String rid, {required bool close}) async {
    if (!await featureConfirm(context, 'إرسال جميع فواتير الجولة؟') ||
        !mounted ||
        busy) {
      return;
    }
    setState(() => busy = true);
    try {
      await featureAction(context, () async {
        if (close) await ref.read(roundsRepositoryProvider).closeRound(rid);
        final published =
            await ref.read(distributionRepositoryProvider).publish(rid);
        if (mounted) {
          setState(() => result =
              'نُشرت: ${published.sent} • تنبيهات داخلية: ${published.notified} • منشورة مسبقاً: ${published.skipped} • تعذرت: ${published.failed}');
        }
      });
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = ref.watch(readyToSendRoundProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('إرسال الفواتير')),
      body: ListView(padding: PortalTokens.pagePadding, children: [
        const Text(
            'تظهر الفاتورة والتنبيه داخل التطبيق لكل مشترك مرتبط بحساب.'),
        if (result != null) PortalPanel(child: Text(result!)),
        FeatureData(
          value: ref.watch(billingRoundsProvider),
          retry: () => ref.invalidate(billingRoundsProvider),
          builder: (snapshot) {
            final rows = snapshot.docs.where((doc) =>
                doc.id == ready ||
                ['closing', 'closed'].contains(doc.data()['status']));
            return rows.isEmpty
                ? const PortalEmptyState('بانتظار اكتمال مزامنة قراءات الجولة')
                : Column(children: [
                    for (final doc in rows)
                      PortalPanel(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'جولة ${DateTime.fromMillisecondsSinceEpoch(doc.data()['date'], isUtc: true).toIso8601String().substring(0, 10)}',
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            if (doc.id == ready)
                              const Text('اكتملت قراءة العدادات ومزامنتها'),
                            PortalActionButton(
                              label: doc.data()['status'] == 'closing'
                                  ? 'استئناف إصدار وإرسال الفواتير'
                                  : 'إرسال الفواتير لجميع المشتركين',
                              busy: busy,
                              onPressed: () => send(doc.id,
                                  close: doc.data()['status'] != 'closed'),
                            ),
                            if (doc.data()['status'] == 'closed')
                              TextButton(
                                onPressed: () =>
                                    context.push('/bill-sharing/${doc.id}'),
                                child: const Text(
                                    'قائمة واتساب / المشاركة اليدوية'),
                              ),
                          ],
                        ),
                      ),
                  ]);
          },
        ),
      ]),
    );
  }
}

class BillSharingScreen extends ConsumerWidget {
  final String rid;
  const BillSharingScreen(this.rid, {super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final marks = ref
            .watch(billSharesProvider(rid))
            .valueOrNull
            ?.docs
            .map((d) => d.id)
            .toSet() ??
        {};
    return Scaffold(
        appBar: AppBar(title: const Text('قائمة واتساب')),
        body: ListView(padding: PortalTokens.pagePadding, children: [
          const Text(
              'افتح المشاركة واختر واتساب والمستلم يدوياً. فتح قائمة المشاركة لا يعني التسليم؛ علّم الفاتورة بعد الإرسال الفعلي.'),
          FeatureData(
              value: ref.watch(shareBillsProvider(rid)),
              retry: () => ref.invalidate(shareBillsProvider(rid)),
              builder: (s) => s.docs.isEmpty
                  ? const PortalEmptyState('لا توجد فواتير للجولة')
                  : Column(children: [
                      for (final d in s.docs)
                        PortalPanel(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                              Text(d.data()['name'],
                                  style:
                                      Theme.of(context).textTheme.titleLarge),
                              SelectableText(billShareText(d.data())),
                              Text(marks.contains(d.id)
                                  ? 'تم تعليمها كمرسلة يدوياً'
                                  : 'لم تُعلّم بعد'),
                              Wrap(children: [
                                TextButton.icon(
                                    onPressed: () => featureAction(
                                        context,
                                        () => ref
                                            .read(
                                                distributionRepositoryProvider)
                                            .share(d.id)),
                                    icon: const Icon(Icons.share_outlined),
                                    label: const Text('فتح المشاركة')),
                                TextButton(
                                    onPressed: () => featureAction(
                                        context,
                                        () => ref
                                            .read(
                                                distributionRepositoryProvider)
                                            .markShared(d.id)),
                                    child: const Text('تم الإرسال يدوياً'))
                              ])
                            ]))
                    ]))
        ]));
  }
}
