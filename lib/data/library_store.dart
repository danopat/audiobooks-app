import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/abs_client.dart';
import '../api/models.dart';
import 'json_store.dart';
import 'stats.dart';

/// The books, progress and bookmarks of the chosen library. What was last
/// loaded is kept on the device, so the app opens at once and works offline.
class LibraryStore extends ChangeNotifier {
  LibraryStore(this._client, this._store);
  final AbsClient _client;
  final JsonStore _store;

  List<Library> libraries = [];
  String? libraryId;
  List<Book> books = [];
  List<Bookmark> _bookmarks = [];
  final _progress = <String, Progress>{};
  bool loading = false;
  bool offline = false;
  bool loadedOnce = false;
  String? error;

  Progress? progressOf(String id) => _progress[id];
  Book? byId(String id) => books.where((b) => b.id == id).firstOrNull;
  List<Bookmark> bookmarksOf(String id) =>
      _bookmarks.where((b) => b.itemId == id).toList()
        ..sort((a, b) => a.time.compareTo(b.time));

  /// Started books, most recently played first.
  List<Book> get inProgress =>
      books.where((b) => _progress[b.id]?.inProgress ?? false).toList()..sort(
        (a, b) =>
            _progress[b.id]!.lastUpdate.compareTo(_progress[a.id]!.lastUpdate),
      );

  List<Book> get recentlyAdded =>
      books.where((b) => !_progress.containsKey(b.id)).toList()
        ..sort((a, b) => b.addedAt.compareTo(a.addedAt));

  /// The books of a series, in reading order.
  List<Book> inSeries(String name) => groupBySeries(books)[name] ?? const [];

  /// The book to read after [book] in its series, if there is one.
  Book? after(Book book) {
    for (final s in book.series) {
      final list = inSeries(parseSeries(s).$1);
      final i = list.indexWhere((b) => b.id == book.id);
      if (i >= 0 && i + 1 < list.length) return list[i + 1];
    }
    return null;
  }

  /// What follows the finished books, last finished first, leaving out books
  /// already started.
  List<Book> get nextUp {
    final finished =
        books.where((b) => _progress[b.id]?.isFinished ?? false).toList()..sort(
          (a, b) => _progress[b.id]!.lastUpdate.compareTo(
            _progress[a.id]!.lastUpdate,
          ),
        );
    final groups = groupBySeries(books);
    final next = <String, Book>{};
    for (final f in finished) {
      for (final s in f.series) {
        final list = groups[parseSeries(s).$1]!;
        final i = list.indexWhere((b) => b.id == f.id) + 1;
        if (i < list.length && !_progress.containsKey(list[i].id)) {
          next[list[i].id] = list[i];
        }
      }
    }
    return next.values.toList();
  }

  Future<void> loadCached() async {
    final j = await _store.read('library');
    if (j is Map<String, dynamic>) {
      libraries = [
        for (final l in j['libraries'] as List)
          Library.fromJson(l as Map<String, dynamic>),
      ];
      libraryId = j['libraryId'] as String?;
      for (final p in j['progress'] as List) {
        _merge(Progress.fromJson(p as Map<String, dynamic>));
      }
      _bookmarks = [
        for (final b in j['bookmarks'] as List)
          Bookmark.fromJson(b as Map<String, dynamic>),
      ];
      await _loadCachedBooks();
      loadedOnce = books.isNotEmpty;
      notifyListeners();
    }
  }

  Future<void> _loadCachedBooks() async {
    final b = await _store.read('books-$libraryId');
    books = b is List
        ? [for (final x in b) Book.fromJson(x as Map<String, dynamic>)]
        : [];
  }

  Future<void> _saveMeta() => _store.write('library', {
    'libraries': [for (final l in libraries) l.toJson()],
    'libraryId': libraryId,
    'progress': [for (final p in _progress.values) p.toJson()],
    'bookmarks': [for (final b in _bookmarks) b.toJson()],
  });

  Future<void> refresh() async {
    if (loading) return;
    loading = true;
    error = null;
    notifyListeners();
    try {
      libraries = await _client.libraries();
      if (!libraries.any((l) => l.id == libraryId)) {
        libraryId = libraries.firstOrNull?.id;
        books = [];
      }
      final id = libraryId;
      final results = await Future.wait([
        id == null ? Future.value(<Book>[]) : _client.books(id),
        _client.me(),
      ]);
      final me = results[1] as (List<Progress>, List<Bookmark>);
      final onServer = {for (final p in me.$1) p.itemId};
      // Progress removed on the server goes, unless it was just made here.
      final recent = DateTime.now().millisecondsSinceEpoch - 60000;
      _progress.removeWhere(
        (k, v) => !onServer.contains(k) && v.lastUpdate < recent,
      );
      me.$1.forEach(_merge);
      _bookmarks = me.$2;
      // The library may have been switched while this was loading.
      if (libraryId == id) {
        books = results[0] as List<Book>;
        if (id != null) {
          await _store.write('books-$id', [for (final b in books) b.raw]);
        }
      }
      offline = false;
      loadedOnce = true;
      await _saveMeta();
    } on OfflineException {
      offline = true;
    } on ApiException catch (e) {
      error = e.message;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Future<void> selectLibrary(String id) async {
    if (id == libraryId) return;
    libraryId = id;
    await _loadCachedBooks();
    notifyListeners();
    await _saveMeta();
    while (loading) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await refresh();
  }

  void _merge(Progress p) {
    final old = _progress[p.itemId];
    if (old == null || p.lastUpdate >= old.lastUpdate) _progress[p.itemId] = p;
  }

  /// Notes progress made on this device.
  void setProgress(Progress p, {bool save = false}) {
    _merge(p);
    notifyListeners();
    if (save) unawaited(_saveMeta());
  }

  /// Where to resume a book: the newer of this device and the server.
  Future<double> resumePosition(Book book) async {
    try {
      final p = await _client
          .progress(book.id)
          .timeout(const Duration(seconds: 4));
      if (p != null) _merge(p);
    } catch (_) {
      // Offline or slow: what the device knows is good enough.
    }
    final p = _progress[book.id];
    if (p == null || p.isFinished) return 0;
    return p.currentTime.clamp(0, book.duration).toDouble();
  }

  /// A book with its chapters and tracks, from the server or the device.
  Future<Book> details(String id) async {
    try {
      final b = await _client.book(id);
      unawaited(_store.write('item-$id', b.raw));
      return b;
    } catch (_) {
      final saved = await _store.read('item-$id');
      if (saved is Map<String, dynamic>) return Book.fromJson(saved);
      rethrow;
    }
  }

  Future<void> setFinished(Book book, bool finished) async {
    await _client.setFinished(book.id, finished);
    setProgress(
      Progress(
        itemId: book.id,
        currentTime: 0,
        duration: book.duration,
        isFinished: finished,
        lastUpdate: DateTime.now().millisecondsSinceEpoch,
      ),
      save: true,
    );
  }

  Future<void> addBookmark(Book book, double time, String title) async {
    final t = time.floor();
    await _client.addBookmark(book.id, t, title);
    _bookmarks = [
      ..._bookmarks.where((b) => b.itemId != book.id || b.time != t),
      Bookmark(itemId: book.id, time: t.toDouble(), title: title),
    ];
    notifyListeners();
    unawaited(_saveMeta());
  }

  /// Gives a bookmark the listener's own words.
  Future<void> renameBookmark(Bookmark b, String title) async {
    await _client.renameBookmark(b.itemId, b.time, title);
    _bookmarks = [
      for (final x in _bookmarks)
        x.itemId == b.itemId && x.time == b.time
            ? Bookmark(itemId: b.itemId, time: b.time, title: title)
            : x,
    ];
    notifyListeners();
    unawaited(_saveMeta());
  }

  /// Listening statistics, or the last ones seen when the server is away.
  Future<ListeningStats> stats() async {
    try {
      final j = await _client.stats();
      // The sessions in it are long and not used.
      j.remove('recentSessions');
      unawaited(_store.write('stats', j));
      return ListeningStats.fromJson(j);
    } catch (_) {
      final saved = await _store.read('stats');
      if (saved is Map<String, dynamic>) return ListeningStats.fromJson(saved);
      rethrow;
    }
  }

  Future<void> removeBookmark(Bookmark b) async {
    await _client.removeBookmark(b.itemId, b.time);
    _bookmarks = _bookmarks.where((x) => x != b).toList();
    notifyListeners();
    unawaited(_saveMeta());
  }
}
