import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:home_widget/home_widget.dart' as hw;
import 'package:http/http.dart' as http;

import '../api/models.dart';
import '../app.dart';
import '../ui/format.dart';

/// Where the widget on the home screen reads what it shows.
abstract class WidgetBoard {
  Future<void> start();
  Future<void> show(Map<String, Object?> values);
  Future<void> showCover(List<int>? bytes);
}

class PhoneWidgetBoard implements WidgetBoard {
  /// The iPhone app and its widget share data through this group.
  static const _group = 'group.com.danopat.audiobooksApp';

  @override
  Future<void> start() async {
    if (Platform.isIOS) await hw.HomeWidget.setAppGroupId(_group);
  }

  @override
  Future<void> show(Map<String, Object?> values) async {
    for (final MapEntry(:key, :value) in values.entries) {
      await hw.HomeWidget.saveWidgetData<Object>(key, value);
    }
    await _redraw();
  }

  @override
  Future<void> showCover(List<int>? bytes) async {
    if (bytes == null) {
      await hw.HomeWidget.saveWidgetData<String>('cover', null);
    } else {
      await hw.HomeWidget.saveFile(
        'cover',
        Uint8List.fromList(bytes),
        extension: 'img',
      );
    }
    await _redraw();
  }

  Future<void> _redraw() => hw.HomeWidget.updateWidget(
    androidName: 'ResumeWidget',
    iOSName: 'ResumeWidget',
  );
}

/// Keeps the home screen widget on the current book.
class HomeWidgetUpdater {
  HomeWidgetUpdater(this._model, this._board, {http.Client? httpClient})
    : _http = httpClient ?? http.Client();
  final AppModel _model;
  final WidgetBoard _board;
  final http.Client _http;
  UserSession? _session;
  Map<String, Object?> _shown = {};
  String? _coverOf;
  DateTime? _coverFailed;
  bool _busy = false;
  bool _again = false;

  void start() {
    _model.addListener(_attach);
    _attach();
  }

  void _attach() {
    final s = _model.session;
    if (s != _session) {
      _session?.player.removeListener(refresh);
      _session?.library.removeListener(refresh);
      _session = s;
      s?.player.addListener(refresh);
      s?.library.addListener(refresh);
    }
    refresh();
  }

  static Book? currentBook(UserSession? s) => s == null
      ? null
      : s.player.book ??
            s.library.inProgress.firstOrNull ??
            // A finished book leaves the way to the next one open.
            s.library.nextUp.firstOrNull;

  Map<String, Object?> _values() {
    final s = _session;
    final b = currentBook(s);
    if (s == null || b == null) {
      return {
        'title': null,
        'author': null,
        'left': null,
        'percent': 0,
        'playing': false,
      };
    }
    final p = s.library.progressOf(b.id);
    return {
      'title': b.title,
      'author': b.author,
      // Whole minutes, so the widget is redrawn at most once a minute.
      'left': p == null || p.currentTime == 0
          ? formatLength(b.duration)
          : p.isFinished
          ? 'Finished'
          : '${formatLength(p.remaining)} left',
      'percent': p == null ? 0 : (p.fraction * 100).round(),
      'playing': s.player.isCurrent(b.id) && s.player.playing,
    };
  }

  /// Updates the widget if what it should show has changed.
  Future<void> refresh() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    try {
      do {
        _again = false;
        final next = _values();
        if ('$next' != '$_shown') {
          _shown = next;
          await _board.show(next);
        }
        await _cover();
      } while (_again);
    } catch (_) {
      // Without the widget the app still works.
    } finally {
      _busy = false;
    }
  }

  Future<void> _cover() async {
    final s = _session;
    final b = currentBook(s);
    final key = b == null || !b.hasCover ? '' : '${b.id}-${b.updatedAt}';
    if (key == _coverOf) return;
    final failed = _coverFailed;
    if (_coverOf == null &&
        failed != null &&
        DateTime.now().difference(failed) < const Duration(minutes: 5)) {
      return;
    }
    if (key.isEmpty) {
      _coverOf = key;
      return _board.showCover(null);
    }
    try {
      final r = await _http
          .get(s!.client.coverUrl(b!, width: 300))
          .timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) throw const HttpException('no cover');
      _coverOf = key;
      _coverFailed = null;
      await _board.showCover(r.bodyBytes);
    } catch (_) {
      // Offline: no cover is better than another book's. Tried again later.
      _coverFailed = DateTime.now();
      if (_coverOf != null) {
        _coverOf = null;
        await _board.showCover(null);
      }
    }
  }
}
