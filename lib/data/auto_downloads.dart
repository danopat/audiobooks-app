import 'dart:async';

import '../player/player_controller.dart';
import 'downloads.dart';
import 'library_store.dart';
import 'settings.dart';

/// Keeps the right books on the phone: fetches the next book of a series
/// before the current one ends, and removes downloads of finished books.
/// Nothing on the server is ever touched.
class AutoDownloads {
  AutoDownloads({
    required this.player,
    required this.library,
    required this.downloads,
    required this.settings,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final PlayerController player;
  final LibraryStore library;
  final Downloads downloads;
  final Settings settings;
  final DateTime Function() _now;
  DateTime? _checked;
  bool _busy = false;

  /// The next book comes when this much of the current one is left.
  static const ahead = Duration(hours: 3);

  /// A finished book stays this long, in case the end was missed.
  static const grace = Duration(days: 1);

  void start() {
    library.addListener(_maybe);
    settings.addListener(_again);
  }

  void stop() {
    library.removeListener(_maybe);
    settings.removeListener(_again);
  }

  void _again() {
    _checked = null;
    _maybe();
  }

  void _maybe() {
    // The library reports progress every few seconds while a book plays.
    final last = _checked;
    if (last != null && _now().difference(last).inSeconds.abs() < 60) return;
    _checked = _now();
    unawaited(check());
  }

  Future<void> check() async {
    if (_busy) return;
    _busy = true;
    try {
      if (settings.removeFinished) await _removeFinished();
      if (settings.downloadNext) await _fetchNext();
    } catch (_) {
      // Offline, most likely. The next check tries again.
    } finally {
      _busy = false;
    }
  }

  Future<void> _removeFinished() async {
    for (final b in downloads.books) {
      final p = library.progressOf(b.id);
      if (p == null || !p.isFinished || player.isCurrent(b.id)) continue;
      final finished = DateTime.fromMillisecondsSinceEpoch(p.lastUpdate);
      if (_now().difference(finished) < grace) continue;
      // Downloaded again after finishing it means it is wanted.
      if (!downloads.savedAt(b).isBefore(finished)) continue;
      await downloads.remove(b.id);
    }
  }

  Future<void> _fetchNext() async {
    final book = player.book ?? library.inProgress.firstOrNull;
    final p = book == null ? null : library.progressOf(book.id);
    if (book == null || p == null) return;
    if (!p.isFinished && (!p.inProgress || p.remaining > ahead.inSeconds)) {
      return;
    }
    final next = library.after(library.byId(book.id) ?? book);
    if (next == null ||
        downloads.knows(next.id) ||
        (library.progressOf(next.id)?.isFinished ?? false)) {
      return;
    }
    final full = await library.details(next.id);
    if (full.hasDetails && !downloads.knows(next.id)) {
      await downloads.download(full, byItself: true);
    }
  }
}
