import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/auth_provider.dart';
import '../../providers/tenant_provider.dart';
import '../../services/firestore_reads.dart';
import '../../models/user_model.dart';
import 'repository.dart';
import 'models.dart';
import 'subscription_activation.dart';
import '../metering/providers.dart';

final roundsRepositoryProvider =
    Provider((ref) => RoundsRepository(ref.watch(tenantStoreProvider)));
final billingSubscribersProvider = StreamProvider((ref) => ref
    .watch(firestoreProvider)
    .collection('billingSubscribers')
    .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
    .autoSnapshots(ref));
final billingRoundsProvider = StreamProvider((ref) => ref
    .watch(firestoreProvider)
    .collection('billingRounds')
    .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
    .autoSnapshots(ref));
final roundAssignmentsProvider = StreamProvider.family((ref, String rid) => ref
    .watch(firestoreProvider)
    .collection('meterAssignments')
    .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
    .where('roundId', isEqualTo: rid)
    .autoSnapshots(ref));
final roundReadingsProvider = StreamProvider.family((ref, String rid) {
  final query = ref
      .watch(firestoreProvider)
      .collection('meterReadings')
      .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
      .where('roundId', isEqualTo: rid);
  if (!firestoreReady(ref, operational: true)) {
    return const Stream<QuerySnapshot<Map<String, dynamic>>>.empty();
  }
  return retryFirestore(() => query.snapshots(includeMetadataChanges: true));
});

final readyToSendRoundProvider = Provider<String?>((ref) {
  if (ref.watch(authProvider).profile?.role != UserRole.admin) return null;
  final active = ref.watch(readerOpenRoundProvider).valueOrNull?.data();
  if (active?['status'] != 'open') return null;
  final rid = active!['roundId'] as String;
  final rounds = ref.watch(billingRoundsProvider).valueOrNull;
  final round = rounds?.docs.where((doc) => doc.id == rid).firstOrNull?.data();
  final readings = ref.watch(roundReadingsProvider(rid)).valueOrNull;
  if (round?['status'] != 'open' ||
      readings == null ||
      readings.metadata.isFromCache ||
      readings.metadata.hasPendingWrites) {
    return null;
  }
  final ids = List<String>.from(round!['subscriberIds']);
  final received = readings.docs.map((doc) => doc.id).toSet();
  return ids.isNotEmpty && ids.every((sid) => received.contains('${rid}_$sid'))
      ? rid
      : null;
});

final cycleBillsProvider = StreamProvider((ref) {
  var q = ref
      .watch(firestoreProvider)
      .collection('cycleBills')
      .where('generatorId', isEqualTo: ref.watch(tenantIdProvider));
  if (ref.watch(authProvider).profile?.role == UserRole.consumer) {
    q = _consumerCycleScope(ref, q).where('published', isEqualTo: true);
  }
  return q.autoSnapshots(ref);
});
final publishedCycleBillsProvider = Provider<AsyncValue<List<CycleBill>>>((
  ref,
) {
  return ref.watch(cycleBillsProvider).whenData((snapshot) {
    final result = distinctCycleBills(
      snapshot.docs
          .where((doc) => doc.data()['published'] == true)
          .map((doc) => CycleBill(doc.id, doc.data())),
    ).toList();
    result.sort((a, b) => b.date.compareTo(a.date));
    return result;
  });
});

final cyclePaymentsProvider = StreamProvider((ref) {
  var q = ref
      .watch(firestoreProvider)
      .collection('cyclePayments')
      .where('generatorId', isEqualTo: ref.watch(tenantIdProvider));
  if (ref.watch(authProvider).profile?.role == UserRole.consumer) {
    q = _consumerCycleScope(ref, q);
  }
  return q.autoSnapshots(ref);
});
final accountBalancesProvider = StreamProvider((ref) {
  var q = ref
      .watch(firestoreProvider)
      .collection('accountBalances')
      .where('generatorId', isEqualTo: ref.watch(tenantIdProvider));
  if (ref.watch(authProvider).profile?.role == UserRole.consumer) {
    q = _consumerCycleScope(ref, q);
  }
  return q.autoSnapshots(ref);
});

final roundPublishedProvider = StreamProvider.family((ref, String rid) => ref
    .watch(firestoreProvider)
    .collection('cycleBills')
    .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
    .where('roundId', isEqualTo: rid)
    .where('published', isEqualTo: false)
    .limit(1)
    .autoSnapshots(ref)
    .map((s) => s.docs.isEmpty));


Query<Map<String, dynamic>> _consumerCycleScope(
    Ref ref, Query<Map<String, dynamic>> query) {
  final link = ref.watch(myBillingLinkProvider).valueOrNull?.data();
  if (link?['activationKey'] is String &&
      link?['generatorId'] == ref.watch(tenantIdProvider)) {
    return query.where('subscriberId', isEqualTo: link!['subscriberId']);
  }
  return query.where('userId', isEqualTo: ref.watch(authProvider).user?.uid ?? '');
}
