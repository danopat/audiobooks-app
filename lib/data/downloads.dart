import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../api/abs_client.dart';
import '../api/models.dart';
import 'json_store.dart';

/// Books saved on the device for offline listening.
class Downloads extends ChangeNotifier {
  Downloads(this._client, this._store, this.dir);
  final AbsClient _client;
  final JsonStore _store;
  final Directory dir;

  final _done = <String, Book>{};
  final _running = <String, double>{};
  final _cancelled = <String>{};

  List<Book> get books => _done.values.toList();
  bool isDownloaded(String id) => _done.containsKey(id);
  Book? bookOf(String id) => _done[id];

  /// How much of a book has arrived, from 0 to 1, or null when not downloading.
  double? progressOf(String id) => _running[id];
  int get totalBytes => _done.values.fold(
    0,
    (sum, b) => sum + b.tracks.fold(0, (s, t) => s + t.size),
  );

  File trackFile(String bookId, Track t) => File(
    p.join(
      dir.path,
      bookId,
      '${t.index}${t.ext.replaceAll(RegExp(r'[^.\w]'), '')}',
    ),
  );

  Future<void> load() async {
    final j = await _store.read('downloads');
    if (j is! List) return;
    for (final raw in j) {
      final b = Book.fromJson(raw as Map<String, dynamic>);
      if (b.tracks.every((t) => trackFile(b.id, t).existsSync())) {
        _done[b.id] = b;
      }
    }
    notifyListeners();
  }

  Future<void> _save() =>
      _store.write('downloads', [for (final b in _done.values) b.raw]);

  /// Downloads every track. A download that stopped part way carries on from
  /// where it was.
  Future<void> download(Book book) async {
    if (_running.containsKey(book.id) || isDownloaded(book.id)) return;
    _cancelled.remove(book.id);
    _running[book.id] = 0;
    notifyListeners();
    final total = book.tracks.fold(0, (s, t) => s + t.size);
    var received = 0;
    var shown = 0.0;
    void count(int n) {
      received += n;
      final f = total == 0 ? 0.0 : (received / total).clamp(0, 1).toDouble();
      _running[book.id] = f;
      if (f - shown >= .01) {
        shown = f;
        notifyListeners();
      }
    }

    try {
      for (final t in book.tracks) {
        await _track(book, t, count);
      }
      _done[book.id] = book;
      await _save();
    } on _Cancelled {
      await _deleteFiles(book.id);
    } finally {
      _running.remove(book.id);
      notifyListeners();
    }
  }

  Future<void> _track(Book book, Track t, void Function(int) count) async {
    final file = trackFile(book.id, t);
    if (await file.exists()) return count(t.size);
    await file.parent.create(recursive: true);
    final part = File('${file.path}.part');
    var have = await part.exists() ? await part.length() : 0;
    if (have >= t.size) have = 0;
    final r = await _client.send(
      'GET',
      '/api/items/${book.id}/file/${t.ino}/download',
      headers: {if (have > 0) 'range': 'bytes=$have-'},
    );
    if (r.statusCode != 200 && r.statusCode != 206) {
      await r.stream.drain<void>();
      throw ApiException(
        r.statusCode,
        r.statusCode == 403
            ? "Your account isn't allowed to download from this server."
            : 'Download failed (${r.statusCode}).',
      );
    }
    if (r.statusCode == 200) have = 0;
    count(have);
    final out = part.openWrite(
      mode: have > 0 ? FileMode.append : FileMode.write,
    );
    try {
      await for (final chunk in r.stream.timeout(const Duration(seconds: 30))) {
        if (_cancelled.contains(book.id)) throw _Cancelled();
        out.add(chunk);
        count(chunk.length);
      }
    } on _Cancelled {
      rethrow;
    } on FileSystemException {
      throw ApiException(0, "There isn't enough space on this device.");
    } catch (_) {
      throw OfflineException();
    } finally {
      try {
        await out.close();
      } on FileSystemException {
        throw ApiException(0, "There isn't enough space on this device.");
      }
    }
    if (t.size > 0 && await part.length() != t.size) {
      await part.delete();
      throw ApiException(0, 'The download was incomplete. Try again.');
    }
    await part.rename(file.path);
  }

  void cancel(String id) => _cancelled.add(id);

  Future<void> remove(String id) async {
    _done.remove(id);
    notifyListeners();
    await _save();
    await _deleteFiles(id);
  }

  Future<void> _deleteFiles(String id) async {
    final d = Directory(p.join(dir.path, id));
    if (await d.exists()) await d.delete(recursive: true);
  }

  Future<void> clear() async {
    _cancelled.addAll(_running.keys);
    _done.clear();
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}

class _Cancelled implements Exception {}
