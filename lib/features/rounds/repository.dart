import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../../services/contact_fields.dart';
import '../../services/payment_alert.dart';
import '../finance/ledger.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../../services/tenant_store.dart';
import '../../models/user_model.dart';
import '../billing_settings/models.dart';
import '../metering/models.dart';
import 'subscription_number.dart';

class RoundIssuanceIncomplete extends StateError {
  final int issued, total;
  final Object cause;
  RoundIssuanceIncomplete(this.issued, this.total, this.cause)
    : super(
        'تم إصدار $issued من $total. استأنف إصدار الفواتير بعد معالجة السبب.',
      );
}

/// Imports and manual creation default to the owner until assigned to a worker.
bool canAssignUnassignedSubscriber(Map<String, dynamic> account, String? ownerUid) {
  final reader = account['readerUid'];
  return account['active'] == true &&
      (reader == null || reader == '' || (ownerUid != null && reader == ownerUid));
}

class RoundsRepository {
  static const _billingTimeout = Duration(seconds: 20);
  final TenantStore store;
  RoundsRepository(this.store);
  FirebaseFirestore get db => store.db;
  Future<TenantActor> owner() async {
    final a = await store.requireOwner();
    if (a.superAdmin) throw StateError('لصاحب المولد فقط');
    return a;
  }

  DocumentReference<Map<String, dynamic>> doc(String c, String id) =>
      db.collection(c).doc(id);
  Future<String> addSubscriber(
      {required String name,
      required String phone,
      required String address,
      required String number,
      required int startingMilli,
      String userId = '',
      String readerUid = '',
      bool bulkImport = false}) async {
    final a = await owner();
    if (name.trim().isEmpty ||
        name.length > 120 ||
        phone.length > 32 ||
        address.length > 240 ||
        number.isEmpty ||
        number.length > 80 ||
        startingMilli < 0 ||
        startingMilli > 1000000000) {
      throw const FormatException('بيانات المشترك غير صالحة');
    }
    final id = bulkImport
        ? 'import_${sha256.convert(utf8.encode(jsonEncode([a.generatorId, number])))}'
        : userId.isEmpty
            ? db.collection('billingSubscribers').doc().id
            : userId;
    if (userId.isNotEmpty) {
      final u = await store.checkedDocument('users', userId);
      if (UserProfile.fromMap(userId, u.data()!).role != UserRole.consumer) {
        throw StateError('الحساب ليس مشتركاً');
      }
    }
    await db.runTransaction((tx) async {
      final ref = doc('billingSubscribers', id);
      final old = await tx.get(ref);
      if (old.exists) throw StateError('المشترك مسجل مسبقاً');
      final link =
          userId.isEmpty ? null : await tx.get(doc('billingLinks', userId));
      if (link?.exists == true) throw StateError('الحساب مرتبط مسبقاً');
      final activation = bulkImport && userId.isEmpty && privateSubscriptionNumber(number)
          ? subscriptionIndexKey(a.generatorId, number) : '';
      final ticket = activation.isEmpty ? null : doc('subscriptionActivation', activation);
      if (ticket != null && (await tx.get(ticket)).exists) {
        throw StateError('رقم اشتراك خاص مكرر؛ تحقق من الملف');
      }
      final account = <String, dynamic>{
        'generatorId': a.generatorId,
        'name': name.trim(),
        'phone': phone,
        'address': address,
        'number': number,
        if (ticket != null) 'activationKey': activation,
        if (bulkImport) 'qrCode': meterQrPayload(id),
        'previousMilli': startingMilli,
        'averageMilli': 0,
        'recentDifferences': <int>[],
        'readerUid': readerUid.isEmpty ? a.uid : readerUid,
        'userId': userId,
        'active': true,
        'lastRoundId': '',
        'linkPending': false
      };
      tx.set(ref, account);
      if (ticket != null) {
        tx.set(ticket, {'generatorId': a.generatorId, 'subscriberId': id, 'claimedBy': ''});
      }

      tx.set(doc('readerSubscriberViews', id), readerSubscriberView(account));
      if (userId.isNotEmpty) {
        tx.set(doc('billingLinks', userId),
            {'generatorId': a.generatorId, 'subscriberId': id});
      }
      tx.set(doc('accountBalances', id), {
        'generatorId': a.generatorId,
        'subscriberId': id,
        'userId': userId,
        'billedAgorot': 0,
        'collectedAgorot': 0
      });
    });
    return id;
  }

  /// Prepares the existing record for first sign-in. It does not link or
  /// otherwise modify the subscriber's authentication account.
  Future<void> prepareNumericSubscription(String sid, String verifiedEmail) async {
    final a = await owner();
    final email = verifiedEmail.trim().toLowerCase();
    if (email.length > 254 ||
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      throw const FormatException('أدخل بريد المشترك الصحيح');
    }
    final member = doc('billingSubscribers', sid);
    await db.runTransaction((tx) async {
      final row = (await tx.get(member)).data();
      final number = row?['number'] as String? ?? '';
      if (row == null ||
          row['generatorId'] != a.generatorId ||
          row['active'] != true ||
          row['userId'] != '' ||
          !numericSubscriptionNumber(number)) {
        throw StateError('هذه الخدمة للأرقام الرقمية النشطة وغير المرتبطة فقط');
      }
      final key = subscriptionIndexKey(a.generatorId, number);
      final ticket = doc('subscriptionActivation', key);
      final existing = (await tx.get(ticket)).data();
      if (existing != null &&
          (existing['subscriberId'] != sid || existing['claimedBy'] != '')) {
        throw StateError('رقم الاشتراك مستخدم في سجل آخر');
      }
      if (existing == null) {
        tx.set(ticket, {
          'generatorId': a.generatorId,
          'subscriberId': sid,
          'claimedBy': '',
          'authorizedEmail': email,
        });
      } else {
        tx.update(ticket, {'authorizedEmail': email});
      }
      tx.update(member, {'activationKey': key});
    });
  }

  Future<int> activatePrivateImportedNumbers() async {
    final a = await owner();
    final round = await doc('readerRounds', a.generatorId).get();
    if (['open', 'preparing', 'closing'].contains(round.data()?['status'])) {
      throw StateError('أنهِ الجولة الحالية قبل تهيئة الأرقام القديمة الخاصة');
    }
    final members = await db.collection('billingSubscribers')
        .where('generatorId', isEqualTo: a.generatorId).get();
    var count = 0;
    for (final member in members.docs) {
      if (!member.id.startsWith('import_') || member.data()['active'] != true ||
          member.data()['userId'] != '' || !privateSubscriptionNumber(member.data()['number'] as String)) {
        continue;
      }
      final indexed = await db.runTransaction((tx) async {
        final row = (await tx.get(member.reference)).data();
        final value = row?['number'] as String? ?? '';
        if (row?['generatorId'] != a.generatorId || row?['active'] != true ||
            row?['userId'] != '' || !privateSubscriptionNumber(value)) return false;
        final key = subscriptionIndexKey(a.generatorId, value);
        final ticket = doc('subscriptionActivation', key);
        final existing = (await tx.get(ticket)).data();
        if (existing != null && existing['subscriberId'] != member.id) return false;
        if (row?['activationKey'] == key) return false;
        if (existing == null) {
          tx.set(ticket, {'generatorId': a.generatorId, 'subscriberId': member.id, 'claimedBy': ''});
        }
        tx.update(member.reference, {'activationKey': key});
        tx.set(doc('readerSubscriberViews', member.id), readerSubscriberView(row!));
        return true;
      });
      if (indexed) count++;
    }
    return count;
  }

  Future<({Set<String> numbers, int activeCount})> subscriberImportState() async {
    final actor = await owner();
    final snapshot = await db
        .collection('billingSubscribers')
        .where('generatorId', isEqualTo: actor.generatorId)
        .get(const GetOptions(source: Source.server));
    return (
      numbers: snapshot.docs.map((row) => (row.data()['number'] as String).trim()).toSet(),
      activeCount: snapshot.docs.where((row) => row.data()['active'] == true).length,
    );
  }

  Future<void> linkAccount(String sid, String uid) async {
    final a = await owner();
    final user = await store.checkedDocument('users', uid);
    if (UserProfile.fromMap(uid, user.data()!).role != UserRole.consumer) {
      throw StateError('حساب مشترك مطلوب');
    }
    final ref = doc('billingSubscribers', sid);
    await db.runTransaction((tx) async {
      final s = await tx.get(ref),
          link = await tx.get(doc('billingLinks', uid));
      if (s.data()?['generatorId'] != a.generatorId ||
          s.data()?['userId'] != '' ||
          link.exists) {
        throw StateError('الربط غير متاح');
      }
      tx.update(ref, {'userId': uid, 'linkPending': true});
      tx.update(doc('accountBalances', sid), {'userId': uid});
      tx.set(doc('billingLinks', uid),
          {'generatorId': a.generatorId, 'subscriberId': sid});
    });
    // Resumable projection: repeat this repair safely after interrupted linking.
    await repairLinks(sid);
  }

  Future<void> repairLinks(String sid) async {
    final a = await owner();
    final s = await doc('billingSubscribers', sid).get();
    if (s.data()?['generatorId'] != a.generatorId) {
      throw StateError('مشترك غير متاح');
    }
    final uid = s.data()!['userId'];
    if (uid == '') return;
    final bills = await db
        .collection('cycleBills')
        .where('generatorId', isEqualTo: a.generatorId)
        .where('subscriberId', isEqualTo: sid)
        .get();
    for (final b in bills.docs) {
      if (b.data()['userId'] != uid) await b.reference.update({'userId': uid});
    }
    final payments = await db
        .collection('cyclePayments')
        .where('generatorId', isEqualTo: a.generatorId)
        .where('subscriberId', isEqualTo: sid)
        .get();
    for (final p in payments.docs) {
      if (p.data()['userId'] != uid) await p.reference.update({'userId': uid});
    }
    await s.reference.update({'linkPending': false});
  }

  Future<void> editSubscriber(String sid,
      {required String name,
      String? phone,
      required String address,
      required String number}) async {
    final a = await owner();
    await db.runTransaction((tx) async {
      final record = await tx.get(doc('billingSubscribers', sid));
      final old = record.data();
      if (old == null || old['generatorId'] != a.generatorId) {
        throw StateError('مشترك غير متاح');
      }
      final editable = (old['userId'] as String? ?? '').isEmpty;
      final value = phone == null ? null : normalizeMobile(phone);
      if (!editable && value != null && value != old['phone']) {
        throw StateError('لا يمكن تعديل جوال مشترك مرتبط بحساب');
      }
      final issue = value == null ? null : contactError(value, '');
      if (issue != null || name.trim().isEmpty || name.length > 120 ||
          address.length > 240 || number.trim().isEmpty || number.length > 80) {
        throw FormatException(issue ?? 'تحقق من بيانات المشترك');
      }
      if (number.trim() != old['number'] && (old['activationKey'] as String? ?? '').isNotEmpty && !editable) {
        throw StateError('لا يمكن تغيير رقم الاشتراك بعد تفعيله');
      }
      final changedNumber = number.trim() != old['number'];
      final newKey = editable && sid.startsWith('import_') && privateSubscriptionNumber(number)
          ? subscriptionIndexKey(a.generatorId, number) : '';
      final newTicket = changedNumber && newKey.isNotEmpty
          ? doc('subscriptionActivation', newKey) : null;
      if (newTicket != null) {
        final existing = (await tx.get(newTicket)).data();
        if (existing != null && existing['subscriberId'] != sid) {
          throw StateError('رقم اشتراك خاص مكرر');
        }
        if (existing == null) {
          tx.set(newTicket, {'generatorId': a.generatorId, 'subscriberId': sid, 'claimedBy': ''});
        }
      }
      final changes = <String, dynamic>{
        'name': name.trim(),
        if (editable && value != null) 'phone': value,
        'address': address.trim(),
        'number': number.trim(),
        if (changedNumber) 'activationKey': newKey,
      };
      tx.update(record.reference, changes);
      if (old['active'] == true) {
        tx.set(doc('readerSubscriberViews', sid), readerSubscriberView({...old, ...changes}));
      }
    });
  }

  Future<String> openRound(DateTime date) async {
    final a = await owner();
    final subs = await db
        .collection('billingSubscribers')
        .where('generatorId', isEqualTo: a.generatorId)
        .where('active', isEqualTo: true)
        .get();
    if (subs.docs.isEmpty || subs.size > 1000) {
      throw StateError('يلزم 1–1000 مشترك في الجولة');
    }
    if(subs.docs.any((s)=>(s.data()['readerUid'] as String? ?? '').isEmpty))throw StateError('هناك مشتركون دون قارئ؛ أسند قارئاً قبل فتح الجولة');
    final settingsDoc = await doc('billingSettings', a.generatorId).get();
    if (!settingsDoc.exists) {
      throw StateError('احفظ إعدادات الفوترة قبل فتح جولة جديدة');
    }
    final settings = BillingSettings.fromMap(settingsDoc.data()!);
    settings.validate();
    final rid = db.collection('billingRounds').doc().id;
    await db.runTransaction((tx) async {
      final active = await tx.get(doc('readerRounds', a.generatorId));
      if (active.exists &&
          !['closed', 'cancelled'].contains(active.data()?['status'])) {
        throw StateError('أكمل أو أغلق الجولة الحالية أولاً');
      }
      tx.set(doc('billingRounds', rid), {
        'generatorId': a.generatorId,
        'status': 'preparing',
        'date': date.millisecondsSinceEpoch,
        'cycleDays': settings.cycleDays,
        'settings': settings.toMap(),
        'subscriberIds': subs.docs.map((s) => s.id).toList(),
        'createdBy': a.uid
      });
      tx.set(doc('readerRounds', a.generatorId), {
        'generatorId': a.generatorId,
        'roundId': rid,
        'status': 'preparing',
        'date': date.millisecondsSinceEpoch,
        'cycleDays': settings.cycleDays
      });
    });
    await prepare(rid);
    return rid;
  }

  Future<void> prepare(String rid) async {
    final a = await owner();
    final r = await doc('billingRounds', rid).get();
    if (r.data()?['generatorId'] == a.generatorId &&
        r.data()?['status'] == 'open') {
      return;
    }
    if (r.data()?['generatorId'] != a.generatorId ||
        r.data()?['status'] != 'preparing') {
      throw StateError('جولة غير متاحة للتحضير');
    }
    final balances = await db.collection('accountBalances')
        .where('generatorId', isEqualTo: a.generatorId).get();
    final outstanding = {
      for (final balance in balances.docs)
        balance.id: (balance.data()['billedAgorot'] as int) -
            (balance.data()['collectedAgorot'] as int),
    };
    for (final sid in List<String>.from(r.data()!['subscriberIds'])) {
      await db.runTransaction((tx) async {
        final freshRound = await tx.get(r.reference);
        if (freshRound.data()?['status'] == 'open') return;
        if (freshRound.data()?['status'] != 'preparing') {
          throw StateError('تغيرت حالة الجولة؛ أعد فتح الشاشة');
        }
        final subscriber = await tx.get(doc('billingSubscribers', sid));
        final data = subscriber.data();
        final ref = doc('meterAssignments', '${rid}_$sid');
        final assignment = await tx.get(ref);
        if (data == null || data['generatorId'] != a.generatorId) {
          throw StateError('مشترك غير متاح');
        }
        if (assignment.exists) {
          tx.update(ref, {'readerUid': data['readerUid']});
          return;
        }
        tx.set(ref, MeterAssignment(
          id: ref.id,
          generatorId: a.generatorId,
          readerUid: data['readerUid'],
          roundId: rid,
          name: data['name'],
          address: data['address'],
          number: readerSafeSubscriptionNumber(data['number'] as String),
          outstandingAgorot: outstanding[sid],
          previousMilli: data['previousMilli'],
          averageMilli: data['averageMilli'],
        ).toMap());
      });
    }
    await db.runTransaction((tx) async {
      final fresh = await tx.get(r.reference),
          active = await tx.get(doc('readerRounds', a.generatorId));
      if (fresh.data()?['status'] == 'open') return;
      if (fresh.data()?['status'] != 'preparing' ||
          active.data()?['roundId'] != rid) {
        throw StateError('تغيرت حالة الجولة؛ أعد فتح الشاشة');
      }
      tx.update(r.reference, {'status': 'open'});
      tx.update(active.reference, {'status': 'open'});
    });
  }

  Future<void> cancelPreparation(String rid) async {
    final a = await owner();
    final bills = await db
        .collection('cycleBills')
        .where('generatorId', isEqualTo: a.generatorId)
        .where('roundId', isEqualTo: rid)
        .limit(1)
        .get();
    if (bills.docs.isNotEmpty) {
      throw StateError('لا يمكن إلغاء جولة صدرت لها فواتير');
    }
    await db.runTransaction((tx) async {
      final r = await tx.get(doc('billingRounds', rid)),
          active = await tx.get(doc('readerRounds', a.generatorId));
      if (r.data()?['generatorId'] != a.generatorId ||
          r.data()?['status'] != 'preparing' ||
          active.data()?['roundId'] != rid) {
        throw StateError('الإلغاء متاح للجولة التي لا تزال قيد التحضير فقط');
      }
      tx.update(r.reference, {'status': 'cancelled'});
      tx.update(active.reference, {'status': 'cancelled'});
    });
  }

  Future<void> refreshReaderSubscriberViews() async {
    final a = await owner();
    final pack = await Future.wait([
      db.collection('billingSubscribers').where('generatorId', isEqualTo: a.generatorId).get(),
      db.collection('readerSubscriberViews').where('generatorId', isEqualTo: a.generatorId).get(),
    ]);
    final existing = {for (final row in pack[1].docs) row.id: row.data()};
    for (final row in pack[0].docs) {
      final data = row.data();
      final projected = readerSubscriberView(data);
      final old = existing[row.id];
      if ((data['active'] != true && old == null) ||
          (data['active'] == true && old != null && projected.entries.every((e) => old[e.key] == e.value))) {
        continue;
      }
      await db.runTransaction((tx) async {
        final fresh = (await tx.get(row.reference)).data();
        if (fresh?['generatorId'] != a.generatorId) return;
        final projection = doc('readerSubscriberViews', row.id);
        if (fresh!['active'] != true) {
          if (old != null) tx.delete(projection);
        } else {
          tx.set(projection, readerSubscriberView(fresh));
        }
      });
    }
  }

  Future<void> assignReader(String sid, String uid) => assignReaderBatch({sid}, uid);

  Future<void> assignReaderBatch(Set<String> ids, String uid,
      {bool onlyUnassigned = false}) async {
    final a = await owner();
    if (ids.isEmpty) return;
    if (ids.length > 1000 || uid.isEmpty) {
      throw const FormatException('تحقق من العامل والمشتركين المحددين');
    }
    // Keep each chunk below Firestore's per-transaction rules access limit.
    final all = ids.toList();
    const size = 3;
    for (var start = 0; start < all.length; start += size) {
      final chunk = all.skip(start).take(size);
      await db.runTransaction((tx) async {
        if (uid != a.uid) {
          final staff = await tx.get(doc('meterStaff', uid));
          if (staff.data()?['generatorId'] != a.generatorId ||
              staff.data()?['active'] != true) {
            throw StateError('عامل غير نشط');
          }
        }
        final active = await tx.get(doc('readerRounds', a.generatorId));
        final data = active.data();
        final rid = ['open', 'preparing'].contains(data?['status'])
            ? data!['roundId'] as String? : null;
        final writes = <void Function()>[];
        for (final sid in chunk) {
          final row = await tx.get(doc('billingSubscribers', sid));
          final current = row.data();
          if (current == null || current['generatorId'] != a.generatorId ||
              current['active'] != true) {
            throw StateError('أحد المشتركين المحددين غير متاح');
          }
          if (onlyUnassigned && !canAssignUnassignedSubscriber(current, a.uid)) {
            // Retrying a completed chunk is safe; never steal another worker's
            // subscriber if the owner list changed since it was displayed.
            if (current['readerUid'] == uid) continue;
            throw StateError('تم إسناد أحد المشتركين لعامل آخر؛ حدّث القائمة وحاول مجدداً');
          }
          if (rid != null) {
            final rowId = '${rid}_$sid';
            final assignment = await tx.get(doc('meterAssignments', rowId));
            if (assignment.exists) {
              final reading = await tx.get(doc('meterReadings', rowId));
              // An already recorded reading remains attributed to its original reader.
              if (!reading.exists) {
                writes.add(() => tx.update(assignment.reference, {'readerUid': uid}));
              }
            }
          }
          writes.add(() {
            tx.update(row.reference, {'readerUid': uid});
            tx.set(doc('readerSubscriberViews', sid),
                readerSubscriberView({...current, 'readerUid': uid}));
          });
        }
        for (final write in writes) {
          write();
        }
      });
    }
  }

  Future<void> ownerReading(String rid, String sid, int current,
      {bool newMeter = false,
      int? starting,
      String reason = '',
      bool confirmed = false}) async {
    final a = await owner();
    final row = await doc('meterAssignments', '${rid}_$sid').get();
    if (row.data()?['generatorId'] != a.generatorId) {
      throw StateError('قراءة غير متاحة');
    }
    final d = row.data()!;
    final r = await doc('billingRounds', rid).get();
    calculateBill(
        previousMilli: d['previousMilli'],
        currentMilli: current,
        settings: BillingSettings.fromMap(r.data()!['settings']),
        newMeter: newMeter,
        startingMilli: starting);
    if (newMeter && reason.trim().isEmpty) {
      throw StateError('سبب تغيير العداد مطلوب');
    }
    if (d['averageMilli'] > 0 &&
        current - d['previousMilli'] > d['averageMilli'] * 3 &&
        !confirmed) {
      throw StateError('أكد القفزة الكبيرة أولاً');
    }
    await doc('meterReadings', '${rid}_$sid').set({
      'generatorId': a.generatorId,
      'roundId': rid,
      'subscriberId': sid,
      'readerUid': d['readerUid'],
      'previousMilli': d['previousMilli'],
      'currentMilli': current,
      'confirmedJump': confirmed,
      'updatedBy': a.uid,
      'updatedAt': FieldValue.serverTimestamp(),
      if (newMeter) ...{
        'newMeter': true,
        'startingMilli': starting,
        'reason': reason
      }
    });
  }

  Future<bool> _allReadingsSynced(TenantActor a, String rid, List<String> ids) async {
    if (ids.isEmpty) return false;
    final readings = await db.collection('meterReadings')
        .where('generatorId', isEqualTo: a.generatorId)
        .where('roundId', isEqualTo: rid)
        .get(const GetOptions(source: Source.server))
        .timeout(_billingTimeout);
    final accepted = readings.docs
        .where((doc) => !doc.metadata.hasPendingWrites)
        .map((doc) => doc.id).toSet();
    return ids.every((sid) => accepted.contains('${rid}_$sid'));
  }

  Future<void> notifyRoundReady(String rid) async {
    final a = await owner();
    final ref = doc('billingRounds', rid);
    final round = (await ref.get()).data();
    if (round?['generatorId'] != a.generatorId ||
        round?['status'] != 'open' || round?['readyNotified'] == true ||
        !await _allReadingsSynced(a, rid, List<String>.from(round!['subscriberIds']))) {
      return;
    }
    await db.runTransaction((tx) async {
      final data = (await tx.get(ref)).data();
      if (data?['generatorId'] != a.generatorId ||
          data?['status'] != 'open' || data?['readyNotified'] == true) {
        return;
      }
      tx.update(ref, {'readyNotified': true});
      tx.set(doc('alerts', 'round_ready_$rid'), {
        'generatorId': a.generatorId,
        'userId': a.uid,
        'title': 'اكتملت قراءة العدادات',
        'body': 'تمت مزامنة جميع القراءات. يمكنك الآن إرسال الفواتير من شاشة إرسال الفواتير.',
        'type': 'roundReadingsComplete',
        'read': false,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
      });
    });
  }

  Future<void> closeRound(
    String rid, {
    void Function(int issued, int total)? onProgress,
    bool Function()? shouldContinue,
  }) async {
    final a = await owner().timeout(_billingTimeout);
    final r = await doc(
      'billingRounds',
      rid,
    ).get(const GetOptions(source: Source.server)).timeout(_billingTimeout);
    if (r.data()?['generatorId'] != a.generatorId) {
      throw StateError('جولة غير متاحة');
    }
    final ids = List<String>.from(r.data()!['subscriberIds']);
    if (r.data()?['status'] == 'closed') {
      onProgress?.call(ids.length, ids.length);
      return;
    }
    // Check acknowledged server readings before first preventing further writes.
    // A closing round already passed that check and cannot accept new readings.
    if (r.data()?['status'] == 'open' &&
        !await _allReadingsSynced(a, rid, ids)) {
      throw StateError('أكمل مزامنة جميع القراءات قبل الإغلاق');
    }
    final active = doc('readerRounds', a.generatorId);
    final closing = await db
        .runTransaction(
          (tx) async {
            final round = (await tx.get(r.reference)).data();
            final running = (await tx.get(active)).data();
            if (round?['status'] == 'closed') return false;
            if (round?['generatorId'] != a.generatorId ||
                running?['roundId'] != rid ||
                !['open', 'closing'].contains(round?['status'])) {
              throw StateError('تغيرت حالة الجولة؛ أعد فتح الشاشة');
            }
            if (round?['status'] == 'open') {
              tx.update(r.reference, {'status': 'closing'});
              tx.update(active, {'status': 'closing'});
            }
            return true;
          },
          timeout: _billingTimeout,
          maxAttempts: 3,
        )
        .timeout(_billingTimeout);
    if (!closing) {
      onProgress?.call(ids.length, ids.length);
      return;
    }

    final existing = await db
        .collection('cycleBills')
        .where('generatorId', isEqualTo: a.generatorId)
        .where('roundId', isEqualTo: rid)
        .get(const GetOptions(source: Source.server))
        .timeout(_billingTimeout);
    final expectedIds = ids.map((sid) => '${rid}_$sid').toSet();
    final issuedIds = existing.docs
        .map((record) => record.id)
        .where(expectedIds.contains)
        .toSet();
    onProgress?.call(issuedIds.length, ids.length);
    Object? firstError;
    for (final sid in ids) {
      if (shouldContinue?.call() == false) {
        throw StateError('توقف الإصدار؛ افتح الجولة واضغط استئناف للمتابعة');
      }
      final bid = '${rid}_$sid';
      if (issuedIds.contains(bid)) continue;
      try {
        await _issue(a, rid, sid);
        issuedIds.add(bid);
        onProgress?.call(issuedIds.length, ids.length);
      } catch (error) {
        firstError ??= error;
        if (error is TimeoutException ||
            error is FirebaseException &&
                [
                  'unavailable',
                  'deadline-exceeded',
                  'permission-denied',
                ].contains(error.code))
          break;
      }
    }
    if (firstError != null) {
      throw RoundIssuanceIncomplete(issuedIds.length, ids.length, firstError);
    }
    await db
        .runTransaction(
          (tx) async {
            final round = (await tx.get(r.reference)).data();
            final running = (await tx.get(active)).data();
            if (round?['status'] == 'closed') return;
            if (round?['status'] != 'closing' || running?['roundId'] != rid) {
              throw StateError('تغيرت حالة الجولة؛ أعد فتح الشاشة');
            }
            tx.update(r.reference, {'status': 'closed'});
            tx.update(active, {'status': 'closed'});
          },
          timeout: _billingTimeout,
          maxAttempts: 3,
        )
        .timeout(_billingTimeout);
  }

  Future<void> _issue(TenantActor a, String rid, String sid) async {
    await db
        .runTransaction(
          (tx) async {
            final bill = doc('cycleBills', '${rid}_$sid'),
                old = await tx.get(bill);
            if (old.exists) return;
            final round = await tx.get(doc('billingRounds', rid)),
                reading = await tx.get(doc('meterReadings', '${rid}_$sid')),
                subscriber = await tx.get(doc('billingSubscribers', sid)),
                balance = await tx.get(doc('accountBalances', sid));
            if (round.data()?['status'] != 'closing' ||
                round.data()?['generatorId'] != a.generatorId ||
                subscriber.data()?['generatorId'] != a.generatorId ||
                !reading.exists ||
                !balance.exists) {
              throw StateError('جولة غير جاهزة');
            }
            final d = reading.data()!,
                s = subscriber.data()!,
                r = round.data()!;
            final ledger = await readLedger(tx, db, a.generatorId);
            final calc = calculateBill(
              previousMilli: d['previousMilli'],
              currentMilli: d['currentMilli'],
              settings: BillingSettings.fromMap(r['settings']),
              newMeter: d['newMeter'] == true,
              startingMilli: d['startingMilli'],
            );
            await applyLedger(tx, db, ledger, [
              {
                'date': r['date'],
                'roundId': rid,
                'billedAgorot': calc.amountAgorot,
                'outstandingAgorot': calc.amountAgorot,
              },
            ]);
            tx.set(bill, {
              'generatorId': a.generatorId,
              'roundId': rid,
              'subscriberId': sid,
              'userId': s['userId'],
              'name': s['name'],
              'date': r['date'],
              'snapshot': calc.toMap(),
              'amountAgorot': calc.amountAgorot,
              'paidAgorot': 0,
              'paymentSequence': 0,
              'pendingPaymentId': '',
              'published': false,
              'status': calc.amountAgorot == 0 ? 'paid' : 'unpaid',
              'revision': 0,
            });
            tx.update(balance.reference, {
              'billedAgorot':
                  (balance.data()?['billedAgorot'] ?? 0) + calc.amountAgorot,
            });
            final recent = [
              ...List<int>.from(s['recentDifferences'] ?? []),
              calc.differenceMilli,
            ];
            if (recent.length > 3) recent.removeAt(0);
            tx.update(subscriber.reference, {
              'previousMilli': calc.currentMilli,
              'lastRoundId': rid,
              'recentDifferences': recent,
              'averageMilli': recent.reduce((a, b) => a + b) ~/ recent.length,
            });
            if (s['active'] == true) {
              tx.set(doc('readerSubscriberViews', sid),
                  readerSubscriberView({...s, 'previousMilli': calc.currentMilli}));
            }
          },
          timeout: _billingTimeout,
          maxAttempts: 3,
        )
        .timeout(_billingTimeout);
  }

  Future<void> correct(String billId, int current, String reason,
      {bool? newMeter, int? starting}) async {
    final a = await owner();
    if (reason.trim().isEmpty || reason.length > 500) {
      throw StateError('سبب التصحيح مطلوب');
    }
    final correction =
        doc('readingCorrections', db.collection('readingCorrections').doc().id);
    await db.runTransaction((tx) async {
      final ref = doc('cycleBills', billId), bill = await tx.get(ref);
      final b = bill.data();
      if (b == null ||
          b['generatorId'] != a.generatorId ||
          b['pendingPaymentId'] != '') {
        throw StateError('فاتورة غير متاحة للتصحيح');
      }
      final round = await tx.get(doc('billingRounds', b['roundId'])),
          active = await tx.get(doc('readerRounds', a.generatorId)),
          sub = await tx.get(doc('billingSubscribers', b['subscriberId'])),
          balance = await tx.get(doc('accountBalances', b['subscriberId']));
      if (round.data()?['status'] != 'closed' ||
          active.data()?['roundId'] != b['roundId'] ||
          !['closed', 'cancelled'].contains(active.data()?['status'])) {
        throw StateError(
            'التصحيح قبل فتح الجولة التالية فقط؛ لا نغيّر سلسلة قراءات لاحقة تلقائياً');
      }
      final ledger = await readLedger(tx, db, a.generatorId);
      final old = Map<String, dynamic>.from(b['snapshot']);
      final calc = calculateBill(
          previousMilli: old['previousMilli'],
          currentMilli: current,
          settings: BillingSettings.fromMap(old['settings']),
          newMeter: newMeter ?? old['newMeter'] == true,
          startingMilli: starting ?? old['startingMilli']);
      if (calc.amountAgorot < (b['paidAgorot'] as int)) {
        throw StateError(
            'اعكس الدفعة المعتمدة أولاً قبل خفض الفاتورة دون المدفوع');
      }
      await applyLedger(tx, db, ledger, [
        {
          'date': b['date'],
          'roundId': b['roundId'],
          'billedAgorot': calc.amountAgorot - b['amountAgorot'],
          'outstandingAgorot': calc.amountAgorot - b['amountAgorot']
        }
      ]);
      tx.update(ref, {
        'snapshot': calc.toMap(),
        'amountAgorot': calc.amountAgorot,
        'status': calc.amountAgorot == b['paidAgorot']
            ? 'paid'
            : b['paidAgorot'] > 0
                ? 'partial'
                : 'unpaid',
        'revision': b['revision'] + 1
      });
      tx.update(balance.reference, {
        'billedAgorot': balance.data()!['billedAgorot'] +
            calc.amountAgorot -
            b['amountAgorot']
      });
      tx.update(sub.reference, {'previousMilli': current});
      final account = sub.data()!;
      if (account['active'] == true) {
        tx.set(doc('readerSubscriberViews', sub.id),
            readerSubscriberView({...account, 'previousMilli': current}));
      }
      tx.set(correction, {
        'generatorId': a.generatorId,
        'billId': billId,
        'before': old,
        'after': calc.toMap(),
        'reason': reason.trim(),
        'by': a.uid,
        'at': FieldValue.serverTimestamp()
      });
    });
  }

  Future<void> submitPayment(String billId,
      {required int amount,
      required int date,
      required String reference,
      required String method,
      bool ownerEntry = false}) async {
    final a = ownerEntry ? await owner() : await store.actor();
    if (amount <= 0 ||
        reference.trim().isEmpty ||
        reference.length > 80 ||
        !['cash', 'bank', 'wallet', 'other', 'jawwalPay', 'bankOfPalestine'].contains(method) ||
        date < 946684800000 ||
        date > DateTime.now().millisecondsSinceEpoch + 86400000) {
      throw const FormatException('بيانات الدفع غير صالحة');
    }
    await db.runTransaction((tx) async {
      final bill = await tx.get(doc('cycleBills', billId));
      final b = bill.data();
      final link = ownerEntry || b?['userId'] == a.uid ? null :
          (await tx.get(doc('billingLinks', a.uid))).data();
      final linked = link?['activationKey'] is String &&
          link?['generatorId'] == a.generatorId && link?['subscriberId'] == b?['subscriberId'];
      if (b == null ||
          b['generatorId'] != a.generatorId ||
          (!ownerEntry && b['userId'] != a.uid && !linked) ||
          (!ownerEntry && b['published'] != true) ||
          b['pendingPaymentId'] != '' ||
          amount > b['amountAgorot'] - b['paidAgorot']) {
        throw StateError('الدفعة غير متاحة أو توجد دفعة قيد المراجعة');
      }
      final ownerUid = ownerEntry
          ? null
          : (await tx.get(doc('generators', a.generatorId)))
              .data()?['ownerUid'] as String?;
      final seq = b['paymentSequence'] + 1, pid = '${billId}_$seq';
      tx.set(doc('cyclePayments', pid), {
        'generatorId': a.generatorId,
        'billId': billId,
        'subscriberId': b['subscriberId'],
        'userId': ownerEntry ? b['userId'] : a.uid,
        'roundId': b['roundId'],
        'amountAgorot': amount,
        'date': date,
        'reference': reference.trim(),
        'method': method,
        'status': 'pending',
        'sequence': seq,
        'submittedAt': FieldValue.serverTimestamp()
      });
      tx.update(
          bill.reference, {'paymentSequence': seq, 'pendingPaymentId': pid});
      if (ownerUid != null && ownerUid.isNotEmpty) {
        tx.set(doc('alerts', 'cycle_payment_$pid'), paymentSubmittedAlert(
          generatorId: a.generatorId,
          ownerUid: ownerUid,
          sourceId: pid,
        ));
      }
    });
  }

  Future<void> reviewPayment(String pid, bool approve,
      {String reason = ''}) async {
    final a = await owner();
    if (!approve && reason.trim().isEmpty) throw StateError('سبب الرفض مطلوب');
    await db.runTransaction((tx) async {
      final payment = await tx.get(doc('cyclePayments', pid));
      final p = payment.data();
      if (p == null || p['generatorId'] != a.generatorId) {
        throw StateError('دفعة غير متاحة');
      }
      if (p['status'] != 'pending') return;
      final bill = await tx.get(doc('cycleBills', p['billId'])),
          balance = await tx.get(doc('accountBalances', p['subscriberId']));
      final b = bill.data()!;
      final ledger = await readLedger(tx, db, a.generatorId);
      if (b['pendingPaymentId'] != pid) throw StateError('المراجعة قديمة');
      final paid = b['paidAgorot'] + (approve ? p['amountAgorot'] : 0);
      if (paid > b['amountAgorot']) throw StateError('الدفعة تتجاوز المستحق');
      if (approve) {
        await applyLedger(tx, db, ledger, [
          {
            'date': p['date'],
            'roundId': b['roundId'],
            'collectedAgorot': p['amountAgorot']
          },
          {
            'date': b['date'],
            'roundId': b['roundId'],
            'outstandingAgorot': -p['amountAgorot']
          }
        ]);
      }
      tx.update(payment.reference, {
        'status': approve ? 'approved' : 'rejected',
        'reason': reason.trim(),
        'reviewedBy': a.uid,
        'reviewedAt': FieldValue.serverTimestamp()
      });
      tx.update(bill.reference, {
        'paidAgorot': paid,
        'pendingPaymentId': '',
        'status': paid == b['amountAgorot']
            ? 'paid'
            : paid > 0
                ? 'partial'
                : 'unpaid'
      });
      if (approve) {
        tx.update(balance.reference, {
          'collectedAgorot':
              balance.data()!['collectedAgorot'] + p['amountAgorot']
        });
      }
    });
  }
}
