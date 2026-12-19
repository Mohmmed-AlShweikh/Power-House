import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/user_model.dart';
import '../../providers/auth_provider.dart';
import '../../providers/tenant_provider.dart';
import '../../services/firestore_reads.dart';
import '../../services/tenant_store.dart';
import 'subscription_number.dart';

enum SubscriptionActivationResult { linked, waiting, notPrivate }

final subscriptionActivationRepositoryProvider = Provider(
  (ref) => SubscriptionActivationRepository(ref.watch(tenantStoreProvider)),
);

final myBillingLinkProvider =
    StreamProvider.autoDispose<DocumentSnapshot<Map<String, dynamic>>?>((ref) {
  final uid = ref.watch(authProvider.select((s) => s.user?.uid));
  if (uid == null || !firestoreReady(ref, operational: true)) {
    return Stream.value(null);
  }
  return ref
      .watch(firestoreProvider)
      .collection('billingLinks')
      .doc(uid)
      .autoSnapshots(ref);
});

final myActivatedSubscriberProvider =
    StreamProvider.autoDispose<Map<String, dynamic>?>((ref) {
  final link = ref.watch(myBillingLinkProvider).valueOrNull?.data();
  final id = link?['subscriberId'];
  if (id is! String ||
      id.isEmpty ||
      link?['generatorId'] != ref.watch(tenantIdProvider)) {
    return Stream.value(null);
  }
  return ref
      .watch(firestoreProvider)
      .collection('billingSubscribers')
      .doc(id)
      .autoSnapshots(ref)
      .map((snapshot) => snapshot.data());
});

class SubscriptionActivationRepository {
  SubscriptionActivationRepository(this.store);
  final TenantStore store;

  Future<SubscriptionActivationResult> claim(String value) async {
    if (!numericSubscriptionNumber(value) &&
        !privateSubscriptionNumber(value)) {
      return SubscriptionActivationResult.notPrivate;
    }
    final actor = await store.actor();
    if (actor.profile.role != UserRole.consumer) {
      throw StateError('التفعيل متاح للمشترك فقط');
    }
    final db = store.db;
    final key = subscriptionIndexKey(actor.generatorId, value);
    final index = db.collection('subscriptionActivation').doc(key);
    final link = db.collection('billingLinks').doc(actor.uid);
    if (numericSubscriptionNumber(value)) {
      try {
        if ((await link.get(const GetOptions(source: Source.server))).exists) {
          return SubscriptionActivationResult.linked;
        }
        final id = 'import_$key';
        final batch = db.batch();
        batch.update(db.collection('billingSubscribers').doc(id), {
          'userId': actor.uid,
          'activationKey': key,
        });
        batch.set(
            index,
            {
              'generatorId': actor.generatorId,
              'subscriberId': id,
              'claimedBy': actor.uid,
            },
            SetOptions(merge: true));
        batch.set(link, {
          'generatorId': actor.generatorId,
          'subscriberId': id,
          'activationKey': key,
        });
        await batch.commit();
        return SubscriptionActivationResult.linked;
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied' && e.code != 'not-found') rethrow;
        // A non-imported account may still have a previously indexed number.
      }
    }
    try {
      return await db.runTransaction((tx) async {
        final existing = await tx.get(link);
        if (existing.exists) return SubscriptionActivationResult.linked;
        final match = (await tx.get(index)).data();
        if (match == null ||
            match['generatorId'] != actor.generatorId ||
            match['claimedBy'] != '' ||
            match['subscriberId'] is! String) {
          return SubscriptionActivationResult.waiting;
        }
        final id = match['subscriberId'] as String;
        if (id.isEmpty) return SubscriptionActivationResult.waiting;
        tx.update(index, {'claimedBy': actor.uid});
        tx.update(db.collection('billingSubscribers').doc(id), {
          'userId': actor.uid,
        });
        tx.set(link, {
          'generatorId': actor.generatorId,
          'subscriberId': id,
          'activationKey': key,
        });
        return SubscriptionActivationResult.linked;
      }, maxAttempts: 3);
    } on FirebaseException catch (e) {
      // Already claimed, unknown, suspended and disagreeing data use one answer.
      if (e.code == 'permission-denied' || e.code == 'not-found') {
        return SubscriptionActivationResult.waiting;
      }
      rethrow;
    }
  }
}
