import 'dart:async';

import 'package:uuid/uuid.dart';

import '../api/abs_client.dart';
import '../api/models.dart';
import 'json_store.dart';

/// Records listening on the device first, then sends it to the server.
///
/// Each stretch of listening is a session with its own id. The server accepts
/// the same session again as an update, and ignores its position when another
/// device has saved a newer one, so sending late or twice is safe.
class ProgressSync {
  ProgressSync(
    this._client,
    this._store, {
    this.device,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final AbsClient _client;
  final JsonStore _store;

  /// Lets the history tell this device's listening from that on others.
  final Map<String, dynamic>? device;
  final DateTime Function() _now;
  final _pending = <String, Map<String, dynamic>>{};
  String? _activeId;
  Future<void>? _flushing;

  int get pendingCount => _pending.length;

  Future<void> load() async {
    final saved = await _store.read('sessions');
    if (saved is List) {
      for (final s in saved.whereType<Map<String, dynamic>>()) {
        _pending['${s['id']}'] = s;
      }
    }
  }

  void begin(Book book, double position, {required bool local}) {
    end();
    final now = _now();
    _activeId = const Uuid().v4();
    _active = {
      'id': _activeId,
      'userId': _client.account.userId,
      'libraryId': book.libraryId,
      'libraryItemId': book.id,
      'bookId': book.mediaId,
      'episodeId': null,
      'mediaType': 'book',
      'displayTitle': book.title,
      'displayAuthor': book.author,
      'duration': book.duration,
      'playMethod': local ? 3 : 0,
      'mediaPlayer': 'just_audio',
      'deviceInfo': ?device,
      'date': _date(now),
      'dayOfWeek': _days[now.weekday - 1],
      'timeListening': 0.0,
      'startTime': position,
      'currentTime': position,
      'startedAt': now.millisecondsSinceEpoch,
      'updatedAt': now.millisecondsSinceEpoch,
    };
  }

  Map<String, dynamic>? _active;

  /// Notes a new position and how many seconds were just listened to.
  void update(double position, double listened) {
    final s = _active;
    if (s == null) return;
    s['currentTime'] = position;
    s['timeListening'] = (s['timeListening'] as double) + listened;
    s['updatedAt'] = _now().millisecondsSinceEpoch;
    // Opening a book without playing or moving is not worth reporting.
    _pending[_activeId!] = s;
  }

  void end() {
    _active = null;
    _activeId = null;
  }

  Future<void> save() => _store.write('sessions', _pending.values.toList());

  /// Saves, then sends everything not yet on the server.
  Future<void> flush() async {
    await save();
    await (_flushing ??= _send().whenComplete(() => _flushing = null));
  }

  Future<void> _send() async {
    for (final s in _pending.values.toList()) {
      final id = '${s['id']}', sentAt = s['updatedAt'];
      try {
        await _client.syncSession(Map.of(s));
      } on OfflineException {
        break;
      } on ApiException catch (e) {
        // A rejected session (such as one for a book this user can't open any
        // more) would be rejected again. Server trouble may pass, but the
        // server also answers 500 for a deleted book, so give up in time.
        final age = _now().millisecondsSinceEpoch - (sentAt as int);
        final mayPass = e.status == 401 || e.status == 429 || e.status >= 500;
        if (mayPass && age < const Duration(days: 30).inMilliseconds) continue;
      }
      if (_pending[id]?['updatedAt'] == sentAt) _pending.remove(id);
    }
    await save();
  }

  static String _date(DateTime d) =>
      '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
  static const _days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
}
