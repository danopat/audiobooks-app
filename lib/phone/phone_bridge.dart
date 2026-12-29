import 'dart:async';

import 'package:flutter/services.dart';

import '../api/models.dart';
import '../app.dart';
import '../ui/format.dart';

/// Answers the parts of the iPhone app that run without the app's own
/// screens: the CarPlay screens and the button on the home screen widget.
class PhoneBridge {
  PhoneBridge(this._model, {MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('com.danopat.audiobooks_app/phone');
  final AppModel _model;
  final MethodChannel _channel;
  UserSession? _session;
  Timer? _soon;

  void start() {
    _channel.setMethodCallHandler(handle);
    _model.addListener(_attach);
    _attach();
    _tellCar(); // It may have connected before the app was ready.
  }

  void _attach() {
    final s = _model.session;
    if (s == _session) return;
    for (final x in [
      _session?.player,
      _session?.library,
      _session?.downloads,
    ]) {
      x?.removeListener(_tellCar);
    }
    _session = s;
    for (final x in [s?.player, s?.library, s?.downloads]) {
      x?.addListener(_tellCar);
    }
    _tellCar();
  }

  /// Asks the car to load its lists again, at most every other second.
  void _tellCar() => _soon ??= Timer(const Duration(seconds: 2), () async {
    _soon = null;
    try {
      await _channel.invokeMethod<void>('changed');
    } on MissingPluginException {
      // No car connected.
    } on PlatformException {
      // Nor here.
    }
  });

  Future<Object?> handle(MethodCall call) async {
    final s = _model.session;
    final args = (call.arguments as Map?) ?? const {};
    if (call.method == 'library') return _library(s);
    if (s == null) return false;
    switch (call.method) {
      case 'toggle':
        await s.player.toggle();
      case 'play':
        final id = args['id'];
        final book =
            s.library.byId('$id') ??
            s.downloads.books.where((b) => b.id == id).firstOrNull;
        if (book == null) return false;
        await s.player.open(book);
        return s.player.error == null;
      case 'chapters':
        return [
          for (final (i, c)
              in (s.player.book?.chapters ?? const <Chapter>[]).indexed)
            {
              'title': c.title,
              'detail': formatLength(c.duration),
              'current': i == s.player.chapterIndex,
            },
        ];
      case 'chapter':
        await s.player.goToChapter(args['index'] as int);
        await s.player.play();
      case 'speed':
        const speeds = [1.0, 1.25, 1.5, 1.75, 2.0];
        await s.player.setSpeed(
          speeds.where((v) => v > s.player.speed + .01).firstOrNull ??
              speeds.first,
        );
      default:
        throw MissingPluginException();
    }
    return true;
  }

  Map<String, Object?> _library(UserSession? s) {
    if (s == null) return {'signedIn': false};
    Map<String, Object?> row(Book b) {
      final p = s.library.progressOf(b.id);
      return {
        'id': b.id,
        'title': b.title,
        'detail': p != null && p.inProgress
            ? '${formatLength(p.remaining)} left'
            : b.author,
        'progress': p?.fraction ?? 0.0,
        'playing': s.player.isCurrent(b.id) && s.player.playing,
        'cover': b.hasCover ? '${s.client.coverUrl(b, width: 300)}' : null,
      };
    }

    int byTitle(Book a, Book b) =>
        a.title.toLowerCase().compareTo(b.title.toLowerCase());
    final series = groupBySeries(s.library.books);
    final names = series.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {
      'signedIn': true,
      'listening': s.library.inProgress.map(row).toList(),
      'next': s.library.nextUp.map(row).toList(),
      'books': ([...s.library.books]..sort(byTitle)).map(row).toList(),
      'series': [
        for (final n in names)
          {'title': n, 'books': series[n]!.map(row).toList()},
      ],
      'downloads': s.downloads.books.map(row).toList(),
    };
  }
}
