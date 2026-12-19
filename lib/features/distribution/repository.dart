import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:async';
import '../../services/tenant_store.dart';
import 'models.dart';

class DistributionRepository {
  final TenantStore store;
  DistributionRepository(this.store);
  static const _timeout = Duration(seconds: 20);
  Future<TenantActor> owner() async {
    final a = await store.requireOwner();
    if (a.superAdmin) throw StateError('لصاحب المولد فقط');
    return a;
  }

  Future<PublishResult> publish(
    String rid, {
    void Function(PublishResult progress)? onProgress,
    bool Function()? shouldContinue,
  }) async {
    final a = await owner().timeout(_timeout);
    final r = await store.db
        .collection('billingRounds')
        .doc(rid)
        .get(const GetOptions(source: Source.server))
        .timeout(_timeout);
    if (r.data()?['generatorId'] != a.generatorId ||
        r.data()?['status'] != 'closed') {
      throw StateError('أغلق الجولة أولاً');
    }
    final ids = List<String>.from(r.data()!['subscriberIds']);
    final existing = await store.db
        .collection('cycleBills')
        .where('generatorId', isEqualTo: a.generatorId)
        .where('roundId', isEqualTo: rid)
        .get(const GetOptions(source: Source.server))
        .timeout(_timeout);
    final saved = {for (final doc in existing.docs) doc.id: doc.data()};
    final accounts = await store.db
        .collection('billingSubscribers')
        .where('generatorId', isEqualTo: a.generatorId)
        .get(const GetOptions(source: Source.server))
        .timeout(_timeout);
    final subscribers = {for (final doc in accounts.docs) doc.id: doc.data()};
    final previouslyPublished = {
      for (final sid in ids)
        if (saved['${rid}_$sid'] case final data?)
          if (cyclePublicationCurrent(data, recipient: cycleAlertRecipient(data, subscribers[sid]))) sid,
    };
    var sent = 0,
        skipped = previouslyPublished.length,
        failed = 0,
        notified = 0,
        unlinked = previouslyPublished
            .where((sid) => cycleAlertRecipient(saved['${rid}_$sid']!, subscribers[sid]).isEmpty)
            .length;
    Object? firstError;
    PublishResult progress() => PublishResult(
      sent: sent,
      skipped: skipped,
      failed: failed,
      notified: notified,
      unlinked: unlinked,
      total: ids.length,
      firstError: firstError,
    );
    onProgress?.call(progress());
    final pending = ids
        .where((sid) => !previouslyPublished.contains(sid))
        .toList();
    for (var i = 0; i < pending.length; i++) {
      if (shouldContinue?.call() == false) return progress();
      final sid = pending[i];
      try {
        final result = await store.db
            .runTransaction(
              (tx) async {
                final ref = store.db
                        .collection('cycleBills')
                        .doc('${rid}_$sid'),
                    snap = await tx.get(ref);
                final b = snap.data();
                if (b == null ||
                    b['generatorId'] != a.generatorId ||
                    b['roundId'] != rid ||
                    b['subscriberId'] != sid) {
                  throw StateError('فاتورة غير متاحة');
                }
                final account = await tx.get(
                    store.db.collection('billingSubscribers').doc(sid));
                final uid = cycleAlertRecipient(b, account.data());
                if (cyclePublicationCurrent(b, recipient: uid)) {
                  return (updated: false, linked: uid.isNotEmpty);
                }
                final balance = uid.isEmpty
                    ? null
                    : (await tx.get(
                        store.db.collection('accountBalances').doc(sid),
                      )).data();
                final total = balance == null
                    ? (b['amountAgorot'] as int) - (b['paidAgorot'] as int)
                    : (balance['billedAgorot'] as int) -
                          (balance['collectedAgorot'] as int);
                // Updating publication and the one deterministic alert atomically
                // makes resuming after a timeout or repeat tap safe.
                tx.update(ref, {
                  'published': true,
                  'publicationRecipient': uid,
                });
                if (uid.isNotEmpty) {
                  tx.set(store.db.collection('alerts').doc('cycle_${ref.id}'), {
                    'generatorId': a.generatorId,
                    'userId': uid,
                    'title': 'فاتورة جولة جديدة',
                    'body': cycleBillAlertBody(b, total),
                    'type': 'newBill',
                    'read': false,
                    'createdAt': DateTime.now().millisecondsSinceEpoch,
                  });
                }
                return (updated: true, linked: uid.isNotEmpty);
              },
              timeout: _timeout,
              maxAttempts: 3,
            )
            .timeout(_timeout);
        if (result.updated) {
          sent++;
          if (result.linked) notified++;
        } else {
          skipped++;
        }
        if (!result.linked) unlinked++;
      } catch (error) {
        failed++;
        firstError ??= error;
        if (error is TimeoutException ||
            error is FirebaseException &&
                [
                  'unavailable',
                  'deadline-exceeded',
                  'permission-denied',
                ].contains(error.code)) {
          failed += pending.length - i - 1;
          break;
        }
      }
      onProgress?.call(progress());
    }
    return progress();
  }
}
