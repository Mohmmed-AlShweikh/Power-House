import 'dart:typed_data';
import 'package:firebase_storage/firebase_storage.dart';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../services/tenant_store.dart';
import '../billing_settings/models.dart';
import 'models.dart';

class MeteringRepository {
  final TenantStore store;
  MeteringRepository(this.store);
  Future<String> invite({int expiresAt = 0}) async {
    final a = await store.requireOwner();
    if (a.superAdmin) {
      throw StateError('لصاحب المولد فقط');
    }
    if (expiresAt != 0 && expiresAt <= DateTime.now().millisecondsSinceEpoch) {
      throw const FormatException('تاريخ انتهاء غير صالح');
    }
    final random = Random.secure();
    final code =
        List.generate(32, (_) => random.nextInt(16).toRadixString(16)).join();
    await store.db.collection('meterInvites').doc(code).set({
      'generatorId': a.generatorId,
      'createdBy': a.uid,
      'createdAt': FieldValue.serverTimestamp(),
      'expiresAt': expiresAt,
      'revoked': false,
      'usedBy': ''
    });
    return code;
  }

  Future<void> revokeInvite(String code) async {
    final a = await store.requireOwner();
    final ref = store.db.collection('meterInvites').doc(code);
    final d = await ref.get();
    if (d.data()?['generatorId'] != a.generatorId) {
      throw StateError('دعوة غير متاحة');
    }
    await ref.update({'revoked': true});
  }

  Future<void> join(
      {required String uid,
      required String email,
      required String code,
      required String name}) async {
    if (store.currentUid() != uid ||
        name.trim().isEmpty ||
        name.length > 120 ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(code)) {
      throw const FormatException('تحقق من الاسم ورمز الدعوة');
    }
    final db = store.db;
    final inv = db.collection('meterInvites').doc(code),
        user = db.collection('users').doc(uid);
    await db.runTransaction((tx) async {
      final i = await tx.get(inv), u = await tx.get(user);
      final d = i.data();
      if (u.exists ||
          d == null ||
          d['revoked'] != false ||
          d['usedBy'] != '' ||
          (d['expiresAt'] != 0 &&
              d['expiresAt'] <= DateTime.now().millisecondsSinceEpoch)) {
        throw StateError('الدعوة غير متاحة أو انتهت صلاحيتها');
      }
      final gid = d['generatorId'];
      tx.set(user, {
        'name': name.trim(),
        'email': email,
        'phone': '',
        'idNumber': '',
        'address': '',
        'credentialVersion': 2,
        'role': 'meter_reader',
        'generatorId': gid,
        'status': 'approved',
        'subscriptionStatus': 'active',
        'ampereLimit': 0,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'inviteCode': code
      });
      tx.set(db.collection('meterStaff').doc(uid), {
        'name': name.trim(),
        'generatorId': gid,
        'active': true,
        'inviteCode': code
      });
      tx.update(inv, {'usedBy': uid});
    });
  }

  Future<void> revokeReader(String uid) async {
    final a = await store.requireOwner();
    final ref = store.db.collection('meterStaff').doc(uid);
    await store.db.runTransaction((tx) async {
      final d = await tx.get(ref);
      if (d.data()?['generatorId'] != a.generatorId) {
        throw StateError('العامل غير متاح');
      }
      tx.update(ref, {'active': false});
      tx.update(store.db.collection('users').doc(uid), {
        'status': 'suspended',
        'rejectionReason': 'تم إلغاء صلاحية قراءة العدادات'
      });
    });
  }

  Future<MeterAssignment> assignment(String id) async {
    final row = await store.db.collection('meterAssignments').doc(id).get();
    if (!row.exists) throw StateError('العداد غير متاح');
    return MeterAssignment.fromMap(id, row.data()!);
  }

  Future<Query<Map<String, dynamic>>?> _activeAssignments() async {
    final actor = await store.actor();
    final round =
        (await store.db.collection('readerRounds').doc(actor.generatorId).get())
            .data();
    if (round?['status'] != 'open') return null;
    return store.db
        .collection('meterAssignments')
        .where('generatorId', isEqualTo: actor.generatorId)
        .where('readerUid', isEqualTo: actor.uid)
        .where('roundId', isEqualTo: round!['roundId']);
  }

  Future<List<MeterAssignment>> search(String text) async {
    final query = await _activeAssignments();
    if (query == null) return [];
    final actor = await store.actor();
    if (!text.contains('/') &&
        text != '.' &&
        text != '..' &&
        text.length <= 80 &&
        !RegExp(r'^__.*__$').hasMatch(text)) {
      final directory = await store.db
          .collection('generators')
          .doc(actor.generatorId)
          .collection('consumers')
          .doc(text)
          .get();
      final token = directory.data()?['qrToken'] as String?;
      if (token != null) {
        final exact = await scan(token);
        if (exact != null) return [exact];
      }
    }
    final results = await Future.wait([
      query.where('number', isEqualTo: text).limit(20).get(),
      query
          .orderBy('name')
          .startAt([text])
          .endAt(['$text\uf8ff'])
          .limit(20)
          .get(),
    ]);
    return {
      for (final result in results)
        for (final row in result.docs)
          row.id: MeterAssignment.fromMap(row.id, row.data())
    }.values.toList();
  }

  Future<MeterAssignment?> scan(String token) async {
    if (!RegExp(r'^[A-Za-z0-9_-]{22}$').hasMatch(token)) return null;
    final actor = await store.actor();
    final index =
        (await store.db.collection('qrIndex').doc(token).get()).data();
    if (index == null || index['generatorId'] != actor.generatorId) return null;
    final active =
        (await store.db.collection('readerRounds').doc(actor.generatorId).get())
            .data();
    if (active?['status'] != 'open') return null;
    try {
      return await assignment("${active!['roundId']}_${index['subscriberId']}");
    } on FirebaseException catch (error) {
      if (error.code == 'permission-denied') return null;
      rethrow;
    } on StateError {
      return null;
    }
  }

  Future<int> balance(String subscriberId) async {
    final data =
        (await store.db.collection('accountBalances').doc(subscriberId).get())
            .data();
    return (data?['billedAgorot'] as int? ?? 0) -
        (data?['collectedAgorot'] as int? ?? 0);
  }

  /// A deterministic row id coalesces offline edits; metadata reports pending writes.
  Future<void> save(MeterAssignment row, int current,
      {bool confirmed = false}) async {
    if (current < row.previousMilli || current > 1000000000) {
      throw const FormatException(
          'القراءة الحالية أقل من السابقة أو خارج النطاق');
    }
    if (row.abnormal(current) && !confirmed) {
      throw StateError('قراءة مرتفعة؛ يلزم التأكيد');
    }
    final a = await store.actor();
    if (a.generatorId != row.generatorId) {
      throw StateError('مولد مختلف');
    }
    await store.db
        .collection('meterReadings')
        .doc(row.id)
        .set(_reading(row, current, a.uid, confirmed));
  }

  Map<String, dynamic> _reading(
          MeterAssignment row, int current, String uid, bool confirmed) =>
      {
        'generatorId': row.generatorId,
        'roundId': row.roundId,
        'subscriberId': row.subscriberId,
        'readerUid': row.readerUid,
        'currentMilli': current,
        'previousMilli': row.previousMilli,
        'confirmedJump': confirmed,
        'updatedBy': uid,
        'updatedAt': FieldValue.serverTimestamp(),
      };

  Future<void> saveOnce(MeterAssignment row, int current,
      {required bool confirmed, Uint8List? jpeg}) async {
    final actor = await store.actor();
    if (actor.generatorId != row.generatorId || actor.uid != row.readerUid) {
      throw StateError('العداد غير مسند إليك');
    }
    if (current < row.previousMilli ||
        current > 1000000000 ||
        (row.abnormal(current) && !confirmed)) {
      throw const FormatException('القراءة الحالية غير صالحة');
    }
    final reading = store.db.collection('meterReadings').doc(row.id);
    String? photoUrl;
    if (jpeg != null) {
      if ((await reading.get()).exists) {
        throw StateError('تم تسجيل قراءة لهذه الجولة');
      }
      final uploadId = store.db.collection('meterReadings').doc().id;
      final photo = FirebaseStorage.instance.ref(
          'meterPhotos/${row.generatorId}/${row.id}/${actor.uid}/$uploadId.jpg');
      await photo.putData(jpeg, SettableMetadata(contentType: 'image/jpeg'));
      photoUrl = await photo.getDownloadURL();
    }
    await store.db.runTransaction((tx) async {
      final saved = await tx.get(reading);
      if (saved.exists) throw StateError('تم تسجيل قراءة لهذه الجولة');
      final db = store.db;
      final round =
          (await tx.get(db.collection('readerRounds').doc(actor.generatorId)))
              .data();
      if (round?['status'] != 'open' || round?['roundId'] != row.roundId) {
        throw StateError('لا توجد جولة مفتوحة لهذا العداد');
      }
      final settings = round?['settings'];
      final accountRef = db.collection('accountBalances').doc(row.subscriberId);
      final account = (await tx.get(accountRef)).data()!;
      final previousBalance = (account['billedAgorot'] as int) -
          (account['collectedAgorot'] as int);
      final calculation = settings is Map<String, dynamic>
          ? calculateBill(
              previousMilli: row.previousMilli,
              currentMilli: current,
              settings: BillingSettings.fromMap(settings),
            )
          : null;
      tx.set(reading, {
        ..._reading(row, current, actor.uid, confirmed),
        'lockedByReader': true,
        if (calculation != null)
          'draftBill': {
            'status': 'draft',
            'differenceMilli': calculation.differenceMilli,
            'priceAgorot': calculation.settings.priceAgorot,
            'amountAgorot': calculation.amountAgorot,
            'previousBalanceAgorot': previousBalance,
            'totalAgorot': calculation.amountAgorot + previousBalance,
          },
        if (photoUrl != null) 'photoUrl': photoUrl,
      });
      tx.update(accountRef, {
        'lastReadingMilli': current,
        'lastReadingRoundId': row.roundId,
      });
    });
  }

  Future<int> parseAndSave(MeterAssignment row, String input,
      {bool confirmed = false}) async {
    final n = parseFixed(input, 3);
    await save(row, n, confirmed: confirmed);
    return n;
  }
}
