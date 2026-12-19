import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../services/operation_errors.dart';
import '../../theme/portal_tokens.dart';
import '../../views/widgets/portal_components.dart';
import '../billing_shared/widgets.dart';
import '../rounds/providers.dart';
import '../rounds/repository.dart';
import 'models.dart';
import 'providers.dart';

class DistributionScreen extends ConsumerStatefulWidget {
  const DistributionScreen({super.key});
  @override
  ConsumerState<DistributionScreen> createState() => _DistributionScreenState();
}

class _DistributionScreenState extends ConsumerState<DistributionScreen> {
  String? _busyRound, _resultRound, _result;
  String _phase = '';
  int _done = 0, _total = 0;

  void _progress(String phase, int done, int total) {
    if (!mounted) return;
    setState(() {
      _phase = phase;
      _done = done;
      _total = total;
    });
  }

  String _errorMessage(Object error) => error is TimeoutException
      ? 'استغرق الاتصال وقتاً طويلاً. أعد المحاولة بعد التحقق من الاتصال.'
      : operationMessage(error);

  Future<void> _send(
    String rid, {
    required bool close,
    required int total,
  }) async {
    if (_busyRound != null ||
        !await featureConfirm(context, 'إرسال فواتير الجولة؟') ||
        !mounted ||
        _busyRound != null) {
      return;
    }
    // Capture the repositories before awaiting; widget disposal can then stop
    // scheduling new work without touching an already-durable invoice.
    final rounds = ref.read(roundsRepositoryProvider);
    final distribution = ref.read(distributionRepositoryProvider);
    setState(() {
      _busyRound = rid;
      _resultRound = null;
      _result = null;
      _phase = close ? 'إصدار الفواتير' : 'نشر الفواتير';
      _done = 0;
      _total = total;
    });
    try {
      if (close) {
        await rounds.closeRound(
          rid,
          onProgress: (done, total) => _progress('إصدار الفواتير', done, total),
          shouldContinue: () => mounted,
        );
      }
      if (!mounted) return;
      _progress('نشر الفواتير', 0, total);
      final published = await distribution.publish(
        rid,
        onProgress: (p) => _progress('نشر الفواتير', p.completed, p.total),
        shouldContinue: () => mounted,
      );
      if (!mounted) return;
      setState(() {
        _resultRound = rid;
        _result =
            'المنشورة: ${published.completed} من ${published.total}'
            ' • تنبيهات جديدة: ${published.notified}'
            ' • بدون حساب مرتبط: ${published.unlinked}'
            ' • تعذرت: ${published.failed}'
            '${published.firstError == null ? '' : '\n${_errorMessage(published.firstError!)}'}';
      });
    } on RoundIssuanceIncomplete catch (error) {
      if (!mounted) return;
      setState(() {
        _resultRound = rid;
        _result = '${error.message}\n${_errorMessage(error.cause)}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _resultRound = rid;
        _result = _errorMessage(error);
      });
    } finally {
      if (mounted) setState(() => _busyRound = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = ref.watch(readyToSendRoundProvider);
    final bills = ref.watch(cycleBillsProvider).valueOrNull;
    final accounts = ref.watch(billingSubscribersProvider).valueOrNull;
    final subscribers = <String, Map<String, dynamic>>{
      if (accounts != null)
        for (final doc in accounts.docs) doc.id: doc.data(),
    };
    final billsByRound = <String, List<Map<String, dynamic>>>{};
    for (final doc in bills?.docs ?? []) {
      final data = doc.data();
      final rid = data['roundId'] as String?;
      if (rid != null) billsByRound.putIfAbsent(rid, () => []).add(data);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('إرسال الفواتير')),
      body: ListView(
        padding: PortalTokens.pagePadding,
        children: [
          const Text(
            'تصدر الفواتير لجميع المشتركين، ويظهر التنبيه داخل التطبيق فقط لمن لديه حساب مرتبط.',
          ),
          const SizedBox(height: PortalTokens.md),
          FeatureData(
            value: ref.watch(billingRoundsProvider),
            retry: () => ref.invalidate(billingRoundsProvider),
            builder: (snapshot) {
              final rows =
                  snapshot.docs
                      .where(
                        (doc) =>
                            doc.id == ready ||
                            [
                              'closing',
                              'closed',
                            ].contains(doc.data()['status']),
                      )
                      .toList()
                    ..sort(
                      (a, b) => (b.data()['date'] as int).compareTo(
                        a.data()['date'] as int,
                      ),
                    );
              return rows.isEmpty
                  ? const PortalEmptyState(
                      'بانتظار اكتمال مزامنة قراءات الجولة',
                    )
                  : Column(
                      children: [
                        for (final doc in rows)
                          _roundPanel(
                            doc.id,
                            doc.data(),
                            billsByRound[doc.id] ?? const [],
                            subscribers: subscribers,
                            ready: doc.id == ready,
                          ),
                      ],
                    );
            },
          ),
        ],
      ),
    );
  }

  Widget _roundPanel(
    String rid,
    Map<String, dynamic> round,
    List<Map<String, dynamic>> bills, {
    required bool ready,
    required Map<String, Map<String, dynamic>> subscribers,
  }) {
    final total = (round['subscriberIds'] as List?)?.length ?? 0;
    String recipient(Map<String, dynamic> bill) =>
        cycleAlertRecipient(bill, subscribers[bill['subscriberId']]);
    final completed = bills
        .where((bill) => cyclePublicationCurrent(bill, recipient: recipient(bill)))
        .length;
    final finished = completed == total && total > 0;
    final publishing = _busyRound == rid;
    final closed = round['status'] == 'closed';
    final closing = round['status'] == 'closing';
    final unlinked = bills
        .where(
          (bill) => bill['published'] == true && recipient(bill).isEmpty,
        )
        .toList();
    return Padding(
      padding: const EdgeInsets.only(bottom: PortalTokens.md),
      child: PortalPanel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'جولة ${DateTime.fromMillisecondsSinceEpoch(round['date'], isUtc: true).toIso8601String().substring(0, 10)}',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (ready) const Text('اكتملت قراءة العدادات ومزامنتها'),
            if (publishing) ...[
              const SizedBox(height: PortalTokens.sm),
              Text('$_phase: $_done من $_total'),
              const SizedBox(height: PortalTokens.sm),
              LinearProgressIndicator(
                value: _total > 0
                    ? (_done / _total).clamp(0.0, 1.0).toDouble()
                    : null,
                semanticsLabel: _phase,
              ),
            ] else if (closed)
              Text('تم نشر $completed من $total'),
            if (_resultRound == rid && _result != null) ...[
              const SizedBox(height: PortalTokens.sm),
              Text(_result!),
            ],
            if (unlinked.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text('بدون حساب مرتبط: ${unlinked.length}'),
                children: [
                  for (final bill in unlinked)
                    ListTile(dense: true, title: Text('${bill['name']}')),
                ],
              ),
            if (!finished && !publishing) ...[
              const SizedBox(height: PortalTokens.sm),
              if (_busyRound == null)
                PortalActionButton(
                  label: closing
                      ? 'استئناف إصدار وإرسال الفواتير'
                      : closed
                      ? 'استئناف نشر الفواتير المتبقية'
                      : 'إرسال الفواتير لجميع المشتركين',
                  onPressed: () => _send(rid, close: !closed, total: total),
                )
              else
                const Text('انتظر حتى تنتهي الجولة قيد المعالجة'),
            ],
          ],
        ),
      ),
    );
  }
}
