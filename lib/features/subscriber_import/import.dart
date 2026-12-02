import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:csv/csv.dart';
import 'package:crypto/crypto.dart';
import 'package:excel/excel.dart';
import '../../services/tenant_store.dart';

class SubscriberImportResult {
  int added = 0;
  int skipped = 0;
  final errors = <String>[];
}

List<List<dynamic>> subscriberRows(String extension, Uint8List bytes) {
  if (extension == 'xlsx') {
    final sheets = Excel.decodeBytes(bytes).tables;
    if (sheets.isEmpty) throw const FormatException('ملف Excel فارغ');
    return sheets.values.first.rows
        .map((row) => row.map((cell) => cell?.value?.toString()).toList())
        .toList();
  }
  final source = utf8.decode(bytes).replaceFirst('\ufeff', '');
  return CsvToListConverter(
    shouldParseNumbers: false,
    eol: source.contains('\r\n') ? '\r\n' : '\n',
  ).convert(source);
}

class SubscriberImport {
  final TenantStore store;
  SubscriberImport(this.store);

  Future<SubscriberImportResult> run(
      String generatorId, String ownerUid, List<List<dynamic>> rows) async {
    final actor = await store.actor();
    if (!actor.superAdmin) throw StateError('الاستيراد للمشرف العام فقط');
    final db = store.db;
    final generator = await db.collection('generators').doc(generatorId).get();
    if (ownerUid.isEmpty || generator.data()?['ownerUid'] != ownerUid) {
      throw StateError('اختر مولداً صالحاً');
    }
    if (rows.isEmpty) throw const FormatException('الملف فارغ');
    final header = rows.first.map((v) => v?.toString().trim()).toList();
    final nameColumn = header.indexOf('name');
    final numberColumn = header.indexOf('subscriptionNumber');
    if (nameColumn < 0 || numberColumn < 0) {
      throw const FormatException(
          'الأعمدة المطلوبة: name و subscriptionNumber');
    }

    final result = SubscriberImportResult();
    final directory =
        db.collection('generators').doc(generatorId).collection('consumers');
    final knownNumbers = <String>{};
    final rosterIds = <String, String>{};
    final ambiguousNumbers = <String>{};

    Future<void> readPages(
        Query<Map<String, dynamic>> query,
        void Function(QueryDocumentSnapshot<Map<String, dynamic>>)
            visit) async {
      QueryDocumentSnapshot<Map<String, dynamic>>? cursor;
      final ordered = query.orderBy(FieldPath.documentId).limit(500);
      while (true) {
        final page = await (cursor == null
                ? ordered
                : ordered.startAfterDocument(cursor))
            .get();
        page.docs.forEach(visit);
        if (page.docs.length < 500) return;
        cursor = page.docs.last;
      }
    }

    await Future.wait([
      readPages(directory, (doc) => knownNumbers.add(doc.id)),
      readPages(
        db
            .collection('billingSubscribers')
            .where('generatorId', isEqualTo: generatorId),
        (doc) {
          final number = doc.data()['number'] as String;
          if (rosterIds.containsKey(number)) ambiguousNumbers.add(number);
          rosterIds[number] = doc.id;
        },
      ),
    ]);
    final random = Random.secure();
    final chunk = <({String name, String number, int line})>[];
    Future<void> flush({bool retryConflicts = true}) async {
      if (chunk.isEmpty) return;
      final batch = db.batch();
      for (final row in chunk) {
        final id = directory.doc(row.number);
        final key = jsonEncode([generatorId, row.number]);
        final existingId = rosterIds[row.number];
        final sid = existingId ??
            'import_${base64Url.encode(sha256.convert(utf8.encode(key)).bytes).replaceAll('=', '')}';
        final token = base64Url
            .encode(List.generate(16, (_) => random.nextInt(256)))
            .replaceAll('=', '');
        batch.set(id, {
          'name': row.name,
          'subscriptionNumber': row.number,
          'generatorId': generatorId,
          'qrToken': token,
          'createdAt': FieldValue.serverTimestamp(),
        });
        batch.set(db.collection('qrIndex').doc(token), {
          'generatorId': generatorId,
          'subscriptionNumber': row.number,
          'subscriberId': sid,
        });
        // Give manually entered subscribers a QR code without touching their history.
        if (existingId != null) continue;
        batch.set(db.collection('billingSubscribers').doc(sid), {
          'generatorId': generatorId,
          'name': row.name,
          'number': row.number,
          'phone': '',
          'address': '',
          'previousMilli': 0,
          'averageMilli': 0,
          'recentDifferences': <int>[],
          'readerUid': ownerUid,
          'userId': '',
          'active': true,
          'lastRoundId': '',
          'linkPending': false,
        });
        batch.set(db.collection('accountBalances').doc(sid), {
          'generatorId': generatorId,
          'subscriberId': sid,
          'userId': '',
          'billedAgorot': 0,
          'collectedAgorot': 0,
        });
      }
      try {
        await batch.commit();
        result.added += chunk.length;
      } on FirebaseException catch (error) {
        if (retryConflicts && error.code == 'permission-denied') {
          final documents = await Future.wait(
            chunk.map((row) => directory.doc(row.number).get()),
          );
          final duplicates =
              documents.where((doc) => doc.exists).map((doc) => doc.id).toSet();
          if (duplicates.isNotEmpty) {
            result.skipped += duplicates.length;
            chunk.removeWhere((row) => duplicates.contains(row.number));
            await flush(retryConflicts: false);
            return;
          }
        }
        for (final row in chunk) {
          result.errors.add('الصف ${row.line}: ${error.code}');
        }
      }
      chunk.clear();
    }

    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      String valueAt(int column) =>
          column < row.length ? row[column]?.toString().trim() ?? '' : '';
      final name = valueAt(nameColumn);
      final number = valueAt(numberColumn);
      if (name.isEmpty && number.isEmpty || knownNumbers.contains(number)) {
        result.skipped++;
      } else if (ambiguousNumbers.contains(number)) {
        result.errors.add('الصف ${i + 1}: رقم الاشتراك مرتبط بأكثر من سجل');
      } else if (name.isEmpty ||
          name.length > 120 ||
          number.isEmpty ||
          number.length > 80 ||
          number.contains('/') ||
          number == '.' ||
          number == '..' ||
          RegExp(r'^__.*__$').hasMatch(number)) {
        result.errors.add('الصف ${i + 1}: الاسم أو رقم الاشتراك غير صالح');
      } else {
        knownNumbers.add(number);
        chunk.add((name: name, number: number, line: i + 1));
        if (chunk.length == 100) await flush();
      }
    }
    await flush();
    return result;
  }
}
