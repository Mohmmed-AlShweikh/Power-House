import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';
import '../../services/tenant_store.dart';
import 'models.dart';

class DistributionRepository {
  final TenantStore store;
  DistributionRepository(this.store);
  static const channel = MethodChannel('generator_portal/share');
  Future<TenantActor> owner() async {
    final a = await store.requireOwner();
    if (a.superAdmin) throw StateError('لصاحب المولد فقط');
    return a;
  }

  Future<PublishResult> publish(String rid) async {
    final a = await owner();
    final r = await store.db.collection('billingRounds').doc(rid).get();
    if (r.data()?['generatorId'] != a.generatorId ||
        r.data()?['status'] != 'closed') {
      throw StateError('أغلق الجولة أولاً');
    }
    final ids = List<String>.from(r.data()!['subscriberIds']);
    var sent = 0, skipped = 0, failed = 0, notified = 0;
    Future<void> publishChunk(List<String> subscriberIds) async {
      final results = await store.db.runTransaction((tx) async {
        final bills = store.db.collection('cycleBills');
        final snapshots = await Future.wait(
          subscriberIds.map((sid) => tx.get(bills.doc('${rid}_$sid'))),
        );
        return snapshots.map((snap) {
          final bill = snap.data();
          if (bill == null || bill['generatorId'] != a.generatorId) return -1;
          final uid = bill['userId'] as String;
          if (bill['published'] == true &&
              (bill['publicationRecipient'] ?? '') == uid) {
            return 0;
          }
          tx.update(
              snap.reference, {'published': true, 'publicationRecipient': uid});
          if (uid.isNotEmpty) {
            tx.set(store.db.collection('alerts').doc('cycle_${snap.id}'), {
              'generatorId': a.generatorId,
              'userId': uid,
              'title': 'فاتورة جولة جديدة',
              'body': 'تم إصدار فاتورة قراءة جديدة. راجع كشف حساب الجولات.',
              'type': 'newBill',
              'read': false,
              'createdAt': DateTime.now().millisecondsSinceEpoch,
            });
          }
          return uid.isEmpty ? 1 : 2;
        }).toList();
      });
      for (final result in results) {
        if (result < 0) {
          failed++;
        } else if (result == 0) {
          skipped++;
        } else {
          sent++;
          if (result == 2) notified++;
        }
      }
    }

    // Alert authorization reads a membership document per recipient.
    const chunkSize = 8;
    for (var start = 0; start < ids.length; start += chunkSize) {
      final end = (start + chunkSize).clamp(0, ids.length);
      final chunk = ids.sublist(start, end);
      try {
        await publishChunk(chunk);
      } on FirebaseException catch (error) {
        if (['unavailable', 'deadline-exceeded'].contains(error.code)) {
          failed += ids.length - start;
          break;
        }
        // A bad recipient should not block other bills in the group.
        for (final sid in chunk) {
          try {
            await publishChunk([sid]);
          } on FirebaseException {
            failed++;
          }
        }
      }
    }
    return PublishResult(sent, skipped, failed, notified);
  }

  Future<void> share(String billId) async {
    final a = await owner();
    final d = await store.db.collection('cycleBills').doc(billId).get();
    if (d.data()?['generatorId'] != a.generatorId) {
      throw StateError('فاتورة غير متاحة');
    }
    await channel
        .invokeMethod<void>('shareText', {'text': billShareText(d.data()!)});
  }

  Future<void> markShared(String billId) async {
    final a = await owner();
    final d = await store.db.collection('cycleBills').doc(billId).get();
    if (d.data()?['generatorId'] != a.generatorId) {
      throw StateError('فاتورة غير متاحة');
    }
    await store.db.collection('billShares').doc(billId).set({
      'generatorId': a.generatorId,
      'billId': billId,
      'roundId': d.data()!['roundId'],
      'status': 'marked',
      'by': a.uid,
      'at': FieldValue.serverTimestamp()
    });
  }
}
