import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/abs_client.dart';
import '../api/models.dart';
import '../data/downloads.dart';
import '../data/library_store.dart';
import '../data/progress_sync.dart';
import '../data/settings.dart';
import 'audio_engine.dart';

/// Seconds to go back when resuming, so the listener finds the thread again.
double rewindAfterPause(Duration pause) => pause.inMinutes >= 60
    ? 20
    : pause.inMinutes >= 5
    ? 10
    : pause.inSeconds >= 30
    ? 3
    : 0;

sealed class SleepTimer {
  const SleepTimer();
}

class SleepAt extends SleepTimer {
  const SleepAt(this.time);
  final DateTime time;
}

class SleepAtPosition extends SleepTimer {
  const SleepAtPosition(this.position);
  final double position;
}

/// The one thing in the app that plays. Screens listen to it for what is
/// playing, and to [position] for where it is.
class PlayerController extends ChangeNotifier {
  PlayerController({
    required this.engine,
    required this.client,
    required this.library,
    required this.downloads,
    required this.sync,
    required this.settings,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    engine.remote
      ..play = play
      ..pause = pause
      ..back = back
      ..forward = forward
      ..seek = seek;
    _subs = [
      engine.states.listen(_onState),
      engine.positions.listen(_onPosition),
      engine.errors.listen(_onError),
    ];
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  final AudioEngine engine;
  final AbsClient client;
  final LibraryStore library;
  final Downloads downloads;
  final ProgressSync sync;
  final Settings settings;
  final DateTime Function() _now;
  late final List<StreamSubscription<dynamic>> _subs;
  late final Timer _ticker;

  Book? book;
  bool playing = false;
  bool buffering = false;
  bool loading = false;
  String? error;
  SleepTimer? sleep;
  int chapterIndex = 0;
  final position = ValueNotifier<double>(0);

  DateTime? _pausedAt;
  DateTime? _streamOpenedAt;
  DateTime? _lastTick;
  int _sinceFlush = 0;
  int _loadId = 0;
  int _retries = 0;
  bool _needsReload = false;

  /// Whether [book] finished opening and can be played.
  bool _opened = false;

  /// Whether the listener asked for sound, even if it is not playing yet.
  bool _wantsPlay = false;

  /// Whether anything happened since the last report. Without this, opening a
  /// book could overwrite a newer position from another device.
  bool _moved = false;
  double _errorAt = 0;

  Chapter? get chapter => book == null || book!.chapters.isEmpty
      ? null
      : book!.chapters[chapterIndex];
  double get speed => settings.speedOf(book?.id);
  bool isCurrent(String bookId) => book?.id == bookId;

  /// Plays a book from where the listener left off, or from [at].
  Future<void> open(Book b, {double? at, bool autoplay = true}) async {
    if (isCurrent(b.id) && _opened) {
      if (at != null) await seek(at);
      if (autoplay) await play();
      return;
    }
    final id = ++_loadId;
    await _finishSession();
    await engine.pause();
    if (id != _loadId) return;
    book = b;
    _opened = false;
    _moved = false;
    _wantsPlay = autoplay;
    playing = false;
    loading = true;
    error = null;
    sleep = null;
    _retries = 0;
    position.value = library.progressOf(b.id)?.currentTime ?? 0;
    chapterIndex = b.chapterIndexAt(position.value);
    notifyListeners();
    try {
      final full =
          downloads.bookOf(b.id) ??
          (b.hasDetails ? b : await library.details(b.id));
      if (id != _loadId) return;
      if (full.tracks.isEmpty) {
        throw ApiException(0, 'This book has no audio files.');
      }
      final start = at ?? await library.resumePosition(full);
      if (id != _loadId) return;
      book = full;
      position.value = start;
      chapterIndex = full.chapterIndexAt(start);
      await _load(start);
      if (id != _loadId) return;
      sync.begin(full, start, local: downloads.isDownloaded(full.id));
      loading = false;
      _opened = true;
      _pausedAt = null;
      _describe();
      notifyListeners();
      if (autoplay) await play();
    } catch (e) {
      if (id != _loadId) return;
      loading = false;
      error = _message(e);
      notifyListeners();
    }
  }

  Future<void> _load(double start) async {
    final b = book!;
    final List<Uri> files;
    if (downloads.isDownloaded(b.id)) {
      files = [for (final t in b.tracks) downloads.trackFile(b.id, t).uri];
      _streamOpenedAt = null;
    } else {
      final urls = await client.openStream(b.id, settings.device);
      files = [for (final t in b.tracks) urls[t.index]!];
      _streamOpenedAt = _now();
    }
    await engine.load(
      files: files,
      starts: [for (final t in b.tracks) t.start],
      position: start,
    );
    await engine.setSpeed(speed);
    _needsReload = false;
  }

  String _message(Object e) => switch (e) {
    OfflineException() =>
      "Can't reach the server. Downloaded books still play.",
    ApiException() => e.message,
    _ => "This book couldn't be played.",
  };

  Future<void> play() async {
    final b = book;
    if (b == null || loading) return;
    if (!_opened) return open(b);
    _wantsPlay = true;
    // The server closes streams that are idle for a day and a half.
    final opened = _streamOpenedAt;
    final stale =
        opened != null && _now().difference(opened) > const Duration(hours: 24);
    var from = position.value;
    final paused = _pausedAt;
    if (paused != null) {
      final pause = _now().difference(paused);
      if (pause.inSeconds > 60) {
        // Another device may have played on in the meantime.
        final latest = await library.resumePosition(b);
        if (book?.id != b.id || !_wantsPlay) return;
        if ((latest - from).abs() > 5) from = latest;
      }
      final back = rewindAfterPause(pause) * speed;
      final floor = b.chapters.isEmpty
          ? 0.0
          : b.chapters[b.chapterIndexAt(from)].start;
      if (back > 0 && from > floor) {
        from = (from - back).clamp(floor, from).toDouble();
      }
    }
    if (from >= b.duration - 1) from = 0;
    if (stale || _needsReload) {
      loading = true;
      error = null;
      notifyListeners();
      try {
        await _load(from);
      } catch (e) {
        error = _message(e);
        _needsReload = true;
        return;
      } finally {
        loading = false;
        notifyListeners();
      }
    } else if (from != position.value) {
      await seek(from);
    }
    _pausedAt = null;
    _lastTick = _now();
    await engine.play();
  }

  Future<void> pause() async {
    _wantsPlay = false;
    await engine.pause();
    if (_pausedAt == null && book != null) _pausedAt = _now();
    _recordIfMoved();
    unawaited(sync.flush());
  }

  Future<void> toggle() => playing ? pause() : play();

  Future<void> seek(double to) async {
    final b = book;
    if (b == null || !_opened) return;
    final t = to.clamp(0, b.duration).toDouble();
    // An end-of-chapter timer follows the listener into another chapter.
    final wasChapterSleep = sleep is SleepAtPosition;
    _setPosition(t);
    if (wasChapterSleep) sleepAtChapterEnd();
    await engine.seek(t);
    _record(0);
  }

  Future<void> back() => seek(position.value - settings.skipBack);
  Future<void> forward() => seek(position.value + settings.skipForward);

  Future<void> goToChapter(int i) async {
    final c = book?.chapters;
    if (c == null || i < 0 || i >= c.length) return;
    await seek(c[i].start);
  }

  Future<void> setSpeed(double s) async {
    settings.setSpeed(book?.id, s);
    await engine.setSpeed(s);
    notifyListeners();
  }

  void sleepIn(Duration d) {
    sleep = SleepAt(_now().add(d));
    notifyListeners();
  }

  void sleepAtChapterEnd() {
    final c = chapter;
    if (c == null) return;
    sleep = SleepAtPosition(c.end);
    notifyListeners();
  }

  void cancelSleep() {
    sleep = null;
    notifyListeners();
  }

  void _onState(EngineState s) {
    if (loading) return;
    final wasPlaying = playing;
    playing = s.playing;
    buffering = s.buffering;
    if (wasPlaying && !playing) {
      // Also reached when a phone call or unplugged headphones pause it.
      if (!s.failed) _wantsPlay = false;
      _pausedAt ??= _now();
      if (s.completed && book != null) {
        position.value = book!.duration;
        _moved = true;
        sleep = null;
        unawaited(engine.pause());
      }
      _recordIfMoved();
      unawaited(sync.flush());
    }
    notifyListeners();
  }

  void _onPosition(double p) {
    if (loading || book == null || !playing) return;
    if (p > _errorAt + 5) _retries = 0;
    final s = sleep;
    _setPosition(p);
    if (s is SleepAtPosition && p >= s.position - .3) _sleepNow();
  }

  void _setPosition(double p) {
    position.value = p;
    final i = book!.chapterIndexAt(p);
    if (i != chapterIndex) {
      chapterIndex = i;
      _describe();
      notifyListeners();
    }
  }

  void _sleepNow() {
    sleep = null;
    unawaited(pause());
    notifyListeners();
  }

  /// Runs each second: counts listening time and watches the sleep timer.
  @visibleForTesting
  void tick() {
    if (!playing || book == null) {
      _lastTick = null;
      return;
    }
    final now = _now();
    final last = _lastTick;
    _lastTick = now;
    if (last != null && !buffering) {
      _record((now.difference(last).inMilliseconds / 1000).clamp(0, 5));
    }
    if (++_sinceFlush >= 15) {
      _sinceFlush = 0;
      unawaited(sync.flush());
    }
    final s = sleep;
    if (s is SleepAt && !now.isBefore(s.time)) _sleepNow();
  }

  void _recordIfMoved() {
    if (_moved) _record(0);
    _moved = false;
  }

  void _record(num listened) {
    final b = book;
    if (b == null || loading) return;
    _moved = true;
    sync.update(position.value, listened.toDouble());
    // Once every few seconds is plenty for the lists on screen.
    if (listened > 0 && _sinceFlush != 0) return;
    library.setProgress(
      Progress(
        itemId: b.id,
        currentTime: position.value,
        duration: b.duration,
        isFinished: b.duration - position.value < 10,
        lastUpdate: _now().millisecondsSinceEpoch,
      ),
      save: listened == 0,
    );
  }

  Future<void> _onError(Object e) async {
    if (loading || book == null) return;
    _needsReload = true;
    // A dropped connection or restarted server: open a new stream, once.
    if (_wantsPlay && _retries++ == 0) {
      _errorAt = position.value;
      await Future<void>.delayed(const Duration(seconds: 2));
      if (_needsReload && _wantsPlay && !loading) await play();
      return;
    }
    playing = false;
    _wantsPlay = false;
    error = downloads.isDownloaded(book!.id)
        ? "This book couldn't be played. Try downloading it again."
        : _message(OfflineException());
    _pausedAt ??= _now();
    _recordIfMoved();
    notifyListeners();
  }

  void _describe() {
    final b = book!;
    engine.describe(
      id: b.id,
      title: b.title,
      chapter: chapter?.title ?? '',
      author: b.author,
      duration: b.duration,
      cover: b.hasCover ? client.coverUrl(b) : null,
    );
  }

  Future<void> _finishSession() async {
    if (book == null) return;
    if (_opened) _recordIfMoved();
    sync.end();
    unawaited(sync.flush());
  }

  /// Stops and forgets the book, for signing out.
  Future<void> close() async {
    _loadId++;
    _wantsPlay = false;
    await engine.stop();
    if (_opened) _recordIfMoved();
    sync.end();
    book = null;
    _opened = false;
    playing = false;
    sleep = null;
    error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    position.dispose();
    super.dispose();
  }
}
