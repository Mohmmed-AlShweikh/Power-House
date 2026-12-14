import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'repository.dart';

class ReadingOutbox extends ChangeNotifier {
  ReadingOutbox(this.repository, this.uid, this.generatorId) {
    unawaited(_load());
  }

  final MeteringRepository repository;
  final String uid;
  final String generatorId;
  final saved = <String, QueuedReading>{};
  Future<SharedPreferences> get _preferences => SharedPreferences.getInstance();
  final _listeners =
      <String, StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>>{};
  final _submitting = <String>{};
  bool _closed = false;

  String get _prefix => 'meter-reading-v1/$uid/$generatorId/';
  int get pendingCount => saved.values.where((entry) => !entry.failed).length;
  int get failedCount => saved.values.where((entry) => entry.failed).length;

  Future<void> _load() async {
    if (uid.isEmpty) return;
    try {
      final preferences = await _preferences;
      if (_closed) return;
      for (final key
          in preferences.getKeys().where((key) => key.startsWith(_prefix))) {
        final id = key.substring(_prefix.length);
        final stored = preferences.getString(key);
        if (saved.containsKey(id) || stored == null) continue;
        try {
          final data = jsonDecode(stored) as Map<String, dynamic>;
          final entry =
              QueuedReading(id, data['name'] as String, data['current'] as int);
          saved[id] = entry;
          _observe(entry);
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
      notifyListeners();
    } catch (error) {
      debugPrint(
          'Unable to restore meter reading status: ${error.runtimeType}');
    }
  }

  Future<void> submit(MeterAssignment row, int current,
      {required bool confirmed}) async {
    if (_closed ||
        row.readerUid != uid ||
        row.generatorId != generatorId ||
        _submitting.contains(row.id)) {
      return;
    }
    final entry = QueuedReading(row.id, row.name, current);
    final previous = saved[row.id];
    _submitting.add(row.id);
    saved[row.id] = entry;
    notifyListeners();
    try {
      final preferences = await _preferences;
      final stored = await preferences.setString(
          '$_prefix${row.id}',
          jsonEncode({
            'name': row.name,
            'current': current,
          }));
      if (!stored) throw StateError('تعذر الحفظ على الجهاز');
    } catch (_) {
      if (!_closed) {
        if (previous == null) {
          saved.remove(row.id);
        } else {
          saved[row.id] = previous;
        }
        notifyListeners();
      }
      rethrow;
    } finally {
      _submitting.remove(row.id);
    }
    if (_closed || saved[row.id] != entry) return;
    // Start the Firestore write before listening for its server acknowledgement.
    unawaited(repository.saveAssigned(row, current, confirmed: confirmed).then(
          (_) => _complete(entry),
          onError: (Object _) => _fail(entry),
        ));
  }

  void _observe(QueuedReading entry) {
    final id = entry.id;
    _listeners[id] = repository.store.db
        .collection('meterReadings')
        .doc(id)
        .snapshots(includeMetadataChanges: true)
        .listen((doc) {
      if (_closed ||
          saved[id] != entry ||
          doc.metadata.isFromCache ||
          doc.metadata.hasPendingWrites) {
        return;
      }
      if (doc.data()?['currentMilli'] == entry.current &&
          doc.data()?['updatedBy'] == uid) {
        unawaited(_complete(entry));
      } else {
        _fail(entry);
      }
    }, onError: (Object _) => _fail(entry));
  }

  void _fail(QueuedReading entry) {
    if (_closed || saved[entry.id] != entry) return;
    entry.failed = true;
    notifyListeners();
  }

  Future<void> _complete(QueuedReading entry) async {
    final id = entry.id;
    if (_closed || saved[id] != entry) return;
    saved.remove(id);
    final listener = _listeners.remove(id);
    if (listener != null) unawaited(listener.cancel());
    try {
      await (await _preferences).remove('$_prefix$id');
    } catch (error) {
      debugPrint('Unable to clear synced meter reading: ${error.runtimeType}');
    }
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    for (final subscription in _listeners.values) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}

class QueuedReading {
  QueuedReading(this.id, this.name, this.current);

  final String id;
  final String name;
  final int current;
  bool failed = false;
}
