import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../api/abs_client.dart';
import '../api/models.dart';
import 'json_store.dart';
import 'transfers.dart';

/// Books saved on the device for offline listening.
///
/// The phone fetches the files, whether or not the app is open. This keeps
/// the list of books wanted, and whenever the app opens or comes back it asks
/// again for any file that is neither here nor on its way.
class Downloads extends ChangeNotifier {
  Downloads(this._client, this._store, this._transfers, this._root);
  final AbsClient _client;
  final JsonStore _store;
  final Transfers _transfers;
  final Directory _root;

  final _done = <String, Book>{};
  final _wanted = <String, Book>{};
  final _errors = <String, String>{};

  /// Unfinished books that the app chose itself. They wait for Wi-Fi.
  final _byItself = <String>{};

  /// Books the person removed, which the app must not fetch by itself again.
  final _declined = <String>{};

  /// How much of each unfinished file has arrived, by book and track.
  final _parts = <String, Map<int, double>>{};
  final _shown = <String, double>{};
  final _renewals = <(String, int), int>{};

  /// Files that failed and have not been asked for again. The phone's list of
  /// active files can still name them for a moment.
  final _failed = <(String, int)>{};
  static const _waiting =
      'The download continues when the server can be reached.';
  StreamSubscription<TransferEvent>? _sub;
  Future<void> _queue = Future.value();

  List<Book> get books => _done.values.toList();
  bool isDownloaded(String id) => _done.containsKey(id);
  Book? bookOf(String id) => _done[id];

  /// How much of a book has arrived, from 0 to 1, or null when it is not
  /// being downloaded.
  double? progressOf(String id) =>
      _wanted.containsKey(id) && !_errors.containsKey(id)
      ? _fraction(_wanted[id]!)
      : null;

  bool isByItself(String id) => _byItself.contains(id);

  /// Whether a book is here, on its way, or was turned down.
  bool knows(String id) =>
      _done.containsKey(id) ||
      _wanted.containsKey(id) ||
      _declined.contains(id);

  /// When a downloaded book arrived.
  DateTime savedAt(Book b) => trackFile(b.id, b.tracks.last).lastModifiedSync();

  /// Why a download stopped, or null.
  String? errorOf(String id) => _errors[id];
  int get totalBytes => _done.values.fold(
    0,
    (sum, b) => sum + b.tracks.fold(0, (s, t) => s + t.size),
  );

  static String _folder(String bookId) => p.join('books', bookId);
  static String _filename(Track t) =>
      '${t.index}${t.ext.replaceAll(RegExp(r'[^.\w]'), '')}';
  File trackFile(String bookId, Track t) =>
      File(p.join(_root.path, _folder(bookId), _filename(t)));

  bool _complete(Book b) =>
      b.tracks.every((t) => trackFile(b.id, t).existsSync());

  double _fraction(Book b) {
    final parts = _parts[b.id] ?? const {};
    var total = 0, have = 0.0;
    for (final t in b.tracks) {
      total += t.size;
      have += t.size * (parts[t.index] ?? 0);
    }
    return total == 0 ? 0 : (have / total).clamp(0, 1).toDouble();
  }

  Future<void> load() async {
    Future<List<Book>> read(String name) async {
      final j = await _store.read(name);
      return j is List
          ? [for (final b in j) Book.fromJson(b as Map<String, dynamic>)]
          : [];
    }

    for (final b in await read('downloads')) {
      if (_complete(b)) _done[b.id] = b;
    }
    for (final b in await read('downloading')) {
      if (!_done.containsKey(b.id)) _wanted[b.id] = b;
    }
    for (final (name, ids) in [
      ('downloading-by-itself', _byItself),
      ('declined', _declined),
    ]) {
      final j = await _store.read(name);
      if (j is List) ids.addAll(j.cast<String>());
    }
    _sub = _transfers.events.listen((e) {
      if (e.state == TransferState.failed) _failed.add((e.bookId, e.track));
      _serial(() => _onEvent(e));
    });
    notifyListeners();
  }

  /// Done when everything the phone reported so far has been handled.
  @visibleForTesting
  Future<void> get idle async {
    Future<void> last;
    do {
      last = _queue;
      await last;
    } while (last != _queue);
  }

  /// Runs one change at a time, so that files finishing together and taps in
  /// between never work on the same book at once.
  Future<void> _serial(Future<void> Function() f) {
    final next = _queue.then((_) => f());
    _queue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _save() => Future.wait([
    _store.write('downloads', [for (final b in _done.values) b.raw]),
    _store.write('downloading', [for (final b in _wanted.values) b.raw]),
    _store.write('downloading-by-itself', _byItself.toList()),
    _store.write('declined', _declined.toList()),
  ]);

  /// Fetches a book. With [byItself] it was not asked for, and waits for
  /// Wi-Fi.
  Future<void> download(Book book, {bool byItself = false}) =>
      _serial(() async {
        if (isDownloaded(book.id) || (byItself && knows(book.id))) return;
        byItself ? _byItself.add(book.id) : _byItself.remove(book.id);
        _declined.remove(book.id);
        _wanted[book.id] = book;
        _errors.remove(book.id);
        _renewals.removeWhere((k, _) => k.$1 == book.id);
        notifyListeners();
        await _save();
        await _fetchMissing(book);
      });

  /// Catches up with what happened while the app was away.
  Future<void> resume() => _serial(() async {
    await _transfers.start();
    for (final b in _wanted.values.toList()) {
      // Other problems, such as a full device, wait for the person.
      if (_errors[b.id] case final e? when e != _waiting) continue;
      _errors.remove(b.id);
      await _fetchMissing(b);
    }
  });

  Future<void> _fetchMissing(Book b) async {
    try {
      // Ask what is on its way before looking at the disk: a file finishing
      // in between is then found there.
      final active = await _transfers.active();
      final parts = _parts[b.id] ??= {};
      final missing = <Track>[];
      for (final t in b.tracks) {
        if (trackFile(b.id, t).existsSync()) {
          parts[t.index] = 1;
        } else if (!active.contains((b.id, t.index)) ||
            _failed.contains((b.id, t.index))) {
          missing.add(t);
        }
      }
      if (_complete(b)) return await _finish(b);
      if (missing.isNotEmpty) {
        final account = await _client.freshAccount();
        final added = await _transfers.add([
          for (final t in missing)
            TransferRequest(
              bookId: b.id,
              bookTitle: b.title,
              track: t.index,
              url: '${account.server}/api/items/${b.id}/file/${t.ino}/download',
              token: account.accessToken,
              folder: _folder(b.id),
              filename: _filename(t),
              byItself: _byItself.contains(b.id),
            ),
        ]);
        _failed.removeAll([for (final t in missing) (b.id, t.index)]);
        if (!added) _errors[b.id] = "The download couldn't start. Try again.";
      }
    } on OfflineException {
      _errors[b.id] = _waiting;
    } on ApiException catch (e) {
      _errors[b.id] = e.message;
    } catch (_) {
      // The phone's download service refused, or the disk did.
      _errors[b.id] = "The download couldn't start. Try again.";
    }
    notifyListeners();
  }

  Future<void> _onEvent(TransferEvent e) async {
    final b = _wanted[e.bookId];
    if (b == null) {
      // A file that landed just after its book was removed.
      if (!_done.containsKey(e.bookId)) await _deleteFiles(e.bookId);
      return;
    }
    final t = b.tracks.where((t) => t.index == e.track).firstOrNull;
    if (t == null) return;
    final parts = _parts[b.id] ??= {};
    switch (e.state) {
      case TransferState.running:
        parts[t.index] = e.fraction;
        final f = _fraction(b);
        if ((f - (_shown[b.id] ?? 0)).abs() < .01) return;
        _shown[b.id] = f;
        notifyListeners();
      case TransferState.complete:
        final file = trackFile(b.id, t);
        final size = file.existsSync() ? file.lengthSync() : -1;
        if (size < 0 || (t.size > 0 && size != t.size)) {
          if (size >= 0) await file.delete();
          parts.remove(t.index);
          return _stop(b, 'The download was incomplete. Try again.');
        }
        parts[t.index] = 1;
        if (_complete(b)) return _finish(b);
        notifyListeners();
      case TransferState.cancelled:
        // From the button on the notification.
        await _forget(b.id);
      case TransferState.failed:
        final key = (b.id, t.index);
        // Already asked for again, along with another file that failed.
        if (!_failed.contains(key)) return;
        parts.remove(t.index);
        // Files waiting their turn for over an hour outlive the sign-in.
        final renewals = _renewals[key] ?? 0;
        if (e.status == 401 && renewals < 2) {
          _renewals[key] = renewals + 1;
          if (renewals > 0) {
            try {
              await _client.freshAccount(always: true);
            } catch (_) {
              // Shown when asking for the files again.
            }
          }
          return _fetchMissing(b);
        }
        if (e.status == 403) {
          await _forget(b.id);
          _errors[b.id] =
              "Your account isn't allowed to download from this server.";
          return notifyListeners();
        }
        _stop(
          b,
          e.noSpace
              ? "There isn't enough space on this device."
              : 'The download stopped. Try again.',
        );
    }
  }

  void _stop(Book b, String why) {
    _errors[b.id] = why;
    notifyListeners();
  }

  Future<void> _finish(Book b) async {
    _wanted.remove(b.id);
    _clearState(b.id);
    _done[b.id] = b;
    await _save();
    notifyListeners();
  }

  void _clearState(String id) {
    _byItself.remove(id);
    _errors.remove(id);
    _parts.remove(id);
    _shown.remove(id);
    _renewals.removeWhere((k, _) => k.$1 == id);
    _failed.removeWhere((k) => k.$1 == id);
  }

  /// Stops a download, or removes a finished one.
  Future<void> remove(String id) => _serial(() => _forget(id));

  Future<void> _forget(String id) async {
    final unfinished = _wanted.remove(id) != null;
    _done.remove(id);
    _declined.add(id);
    _clearState(id);
    notifyListeners();
    await _save();
    if (unfinished) await _transfers.cancel(id);
    await _deleteFiles(id);
  }

  Future<void> _deleteFiles(String id) async {
    final d = Directory(p.join(_root.path, _folder(id)));
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Removes everything, for signing out.
  Future<void> clear() async {
    await close();
    await _transfers.cancelAll();
    _wanted.clear();
    _done.clear();
    final d = Directory(p.join(_root.path, 'books'));
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Stops listening. Files on their way keep coming.
  Future<void> close() async {
    await _sub?.cancel();
    await _queue;
  }
}
