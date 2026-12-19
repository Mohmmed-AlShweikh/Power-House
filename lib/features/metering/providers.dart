import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/tenant_provider.dart';
import '../../providers/auth_provider.dart';
import '../../services/firestore_reads.dart';
import 'repository.dart';
import 'reading_outbox.dart';
import 'models.dart';

final meteringRepositoryProvider = Provider(
  (ref) => MeteringRepository(ref.watch(tenantStoreProvider)),
);
final meterStaffProvider = StreamProvider(
  (ref) => ref
      .watch(firestoreProvider)
      .collection('meterStaff')
      .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
      .autoSnapshots(ref),
);
final meterInvitesProvider = StreamProvider(
  (ref) => ref
      .watch(firestoreProvider)
      .collection('meterInvites')
      .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
      .autoSnapshots(ref),
);
final readerOpenRoundProvider = StreamProvider(
  (ref) => ref
      .watch(firestoreProvider)
      .collection('readerRounds')
      .doc(ref.watch(tenantIdProvider))
      .autoSnapshots(ref),
);
final meterAssignmentSnapshotProvider =
    StreamProvider<QuerySnapshot<Map<String, dynamic>>?>((ref) {
      final uid = ref.watch(authProvider).user?.uid ?? '';
      final round = ref.watch(readerOpenRoundProvider).valueOrNull?.data();
      if (round == null || round['status'] != 'open') return Stream.value(null);
      final query = ref
          .watch(firestoreProvider)
          .collection('meterAssignments')
          .where('roundId', isEqualTo: round['roundId'])
          .where('readerUid', isEqualTo: uid)
          .where('generatorId', isEqualTo: ref.watch(tenantIdProvider));
      return firestoreReady(ref, operational: true)
          ? retryFirestore(() => query.snapshots(includeMetadataChanges: true))
          : const Stream.empty();
    });
final meterAssignmentsProvider = Provider<AsyncValue<List<MeterAssignment>>>(
  (ref) => ref
      .watch(meterAssignmentSnapshotProvider)
      .whenData(
        (snapshot) =>
            snapshot?.docs
                .map((doc) => MeterAssignment.fromMap(doc.id, doc.data()))
                .toList() ??
            [],
      ),
);
final meterReadingProvider = StreamProvider.family<MeterReading?, String>((
  ref,
  id,
) {
  if (!firestoreReady(ref, operational: true)) {
    return const Stream.empty();
  }
  return retryFirestore(
    () => ref
        .watch(firestoreProvider)
        .collection('meterReadings')
        .doc(id)
        .snapshots(includeMetadataChanges: true),
  ).map(
    (d) => d.exists
        ? MeterReading(d.id, d.data()!, pending: d.metadata.hasPendingWrites)
        : null,
  );
});

final readingOutboxProvider = ChangeNotifierProvider.autoDispose(
  (ref) => ReadingOutbox(
    ref.watch(meteringRepositoryProvider),
    ref.watch(authProvider.select((auth) => auth.user?.uid)) ?? '',
    ref.watch(tenantIdProvider),
  ),
);

final readerSubscriberViewsProvider = StreamProvider.autoDispose((ref) {
  final uid = ref.watch(authProvider.select((auth) => auth.user?.uid)) ?? '';
  return ref
      .watch(firestoreProvider)
      .collection('readerSubscriberViews')
      .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
      .where('readerUid', isEqualTo: uid)
      .autoSnapshots(ref)
      .map(
        (s) => s.docs.map((d) => ReaderSubscriber.fromMap(d.data())).toList(),
      );
});

Query<Map<String, dynamic>> _ownReadings(Ref ref) {
  final uid = ref.watch(authProvider.select((auth) => auth.user?.uid)) ?? '';
  return ref
      .watch(firestoreProvider)
      .collection('meterReadings')
      .where('generatorId', isEqualTo: ref.watch(tenantIdProvider))
      .where('readerUid', isEqualTo: uid)
      .where('updatedBy', isEqualTo: uid);
}

final lastReaderReadingProvider = StreamProvider.autoDispose(
  (ref) => _ownReadings(ref)
      .orderBy('updatedAt', descending: true)
      .limit(1)
      .autoSnapshots(ref)
      .map((s) => s.docs.firstOrNull?.data()),
);

final readerRoundHistoryProvider = StreamProvider.autoDispose.family(
  (ref, String roundId) =>
      _ownReadings(ref).where('roundId', isEqualTo: roundId).autoSnapshots(ref),
);
