import 'dart:async';

import '../api/abs_client.dart';
import 'json_store.dart';

/// One uninterrupted piece of listening, from one place in a book to another.
class Stretch {
  Stretch({
    required this.from,
    required this.to,
    required this.startedAt,
    required this.endedAt,
    this.elsewhere = false,
  });
  double from;
  double to;
  final DateTime startedAt;
  DateTime endedAt;

  /// Whether it was on another device.
  final bool elsewhere;

  factory Stretch.fromJson(Map<String, dynamic> j) => Stretch(
    from: (j['from'] as num).toDouble(),
    to: (j['to'] as num).toDouble(),
    startedAt: DateTime.fromMillisecondsSinceEpoch(j['startedAt'] as int),
    endedAt: DateTime.fromMillisecondsSinceEpoch(j['endedAt'] as int),
  );
  Map<String, dynamic> toJson() => {
    'from': from,
    'to': to,
    'startedAt': startedAt.millisecondsSinceEpoch,
    'endedAt': endedAt.millisecondsSinceEpoch,
  };

  bool get tooShort => endedAt.difference(startedAt).inSeconds < 10;
}

/// Where in each book the listener has been. A jump starts a new stretch, so
/// the place before it can always be found again.
class History {
  History(this._client, this._store, {this.deviceId, DateTime Function()? now})
    : _now = now ?? DateTime.now;
  final AbsClient _client;
  final JsonStore _store;
  final String? deviceId;
  final DateTime Function() _now;

  static const _kept = 200;
  String? _bookId;
  List<Stretch> _stretches = [];
  Future<void>? _loading;

  Future<List<Stretch>> _read(String bookId) async {
    final j = await _store.read('history-$bookId');
    return j is List
        ? [for (final s in j) Stretch.fromJson(s as Map<String, dynamic>)]
        : [];
  }

  /// Makes [bookId] the book that [reach] is about.
  Future<void> open(String bookId) async {
    if (_bookId == bookId) return _loading;
    await save();
    _bookId = bookId;
    _stretches = [];
    await (_loading = () async {
      final saved = await _read(bookId);
      // Listening may have begun while the file was read.
      if (_bookId == bookId) _stretches = [...saved, ..._stretches];
    }());
  }

  /// Notes that the open book is playing at [position]. Called every second.
  void reach(double position) {
    final now = _now();
    final last = _stretches.lastOrNull;
    if (last != null &&
        (position - last.to).abs() < 60 &&
        now.difference(last.endedAt) < const Duration(minutes: 30)) {
      // Skipping back a little is still the same stretch.
      if (position < last.from) last.from = position;
      last.to = position;
      last.endedAt = now;
      return;
    }
    if (last != null && last.tooShort) _stretches.removeLast();
    _stretches.add(
      Stretch(from: position, to: position, startedAt: now, endedAt: now),
    );
    if (_stretches.length > _kept) _stretches.removeAt(0);
  }

  Future<void> save() async {
    final id = _bookId;
    if (id == null || _stretches.isEmpty) return;
    await _loading;
    if (id != _bookId) return;
    await _store.write('history-$id', [for (final s in _stretches) s.toJson()]);
  }

  /// What this device knows about the open book, the latest first.
  List<Stretch> get here => [
    for (final s in _stretches.reversed)
      if (!s.tooShort) s,
  ];

  /// Listening to a book on other devices.
  Future<List<Stretch>> elsewhere(String bookId) async => [
    for (final s in await _client.sessions(bookId))
      if (s.deviceId != deviceId && s.listened >= 10)
        Stretch(
          from: s.from,
          to: s.to,
          startedAt: DateTime.fromMillisecondsSinceEpoch(s.startedAt),
          endedAt: DateTime.fromMillisecondsSinceEpoch(s.updatedAt),
          elsewhere: true,
        ),
  ];
}
