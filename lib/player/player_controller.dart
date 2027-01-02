import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/abs_client.dart';
import '../api/models.dart';
import '../data/downloads.dart';
import '../data/history.dart';
import '../data/library_store.dart';
import '../data/progress_sync.dart';
import '../data/settings.dart';
import 'audio_engine.dart';

/// Seconds to go back when resuming, so the listener finds the thread again.
double rewindAfterPause(Duration pause) => pause.inHours >= 24
    ? 30
    : pause.inMinutes >= 60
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
  const SleepAt(this.time, this.length);
  final DateTime time;

  /// What was asked for, which a shake gives again.
  final Duration length;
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
    required this.history,
    this._shakes,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    engine.remote
      ..play = play
      ..pause = pause
      ..back = back
      ..forward = forward
      ..seek = (p) async {
        if (settings.lockScreenSeek) await seek(p);
      };
    settings.addListener(_applySettings);
    _applySettings();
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
  final History history;
  final Stream<void> Function()? _shakes;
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

  /// Where the listener was before jumps, the latest last.
  List<double> places = [];
  double? _runFrom;
  bool _runNoted = false;
  DateTime? _lastJump;
  double _sinceJump = double.infinity;

  /// The place to offer going back to, for ten minutes of listening after a
  /// jump. That is long enough to notice one that a pocket made.
  double? get returnTo =>
      places.isNotEmpty && _sinceJump < 600 ? places.last : null;

  /// How long before the end the sleep timer starts turning the sound down,
  /// and a shake gives more time.
  static const sleepWarning = 30;
  StreamSubscription<void>? _shaking;
  double _volume = 1;

  /// Whether the timer stopped playback, so the listener may have dozed off.
  bool _slept = false;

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

  /// How much louder than recorded the book plays, in decibels.
  double get boost => settings.boostOf(book?.id);
  void setBoost(double decibels) => settings.setBoost(book?.id, decibels);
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
    _clearSleep();
    _slept = false;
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
      var start = at;
      if (start == null) {
        start = await library.resumePosition(full);
        final last = library.progressOf(full.id)?.lastUpdate;
        if (last != null) {
          start = _rewound(
            full,
            start,
            _now().difference(DateTime.fromMillisecondsSinceEpoch(last)),
          );
        }
      }
      if (id != _loadId) return;
      book = full;
      places = settings.placesOf(full.id);
      _runFrom = null;
      _sinceJump = double.infinity;
      unawaited(history.open(full.id));
      final saved = library.progressOf(full.id);
      if (at != null && saved != null && saved.inProgress) {
        _noteJump(saved.currentTime, at);
      }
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
      // Paused in the meantime, from the lock screen or the widget.
      if (autoplay && _wantsPlay) await play();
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
    _boost = null; // A newly made player may have forgotten it.
    _applySettings();
    _needsReload = false;
  }

  String _message(Object e) => switch (e) {
    OfflineException() =>
      "Can't reach the server. Downloaded books still play.",
    ApiException() => e.message,
    _ => "This book couldn't be played.",
  };

  Future<void> play() async {
    // With nothing open yet, as from the widget: the last book.
    final b = book ?? library.inProgress.firstOrNull;
    if (b == null || loading) return;
    if (!_opened) return open(b);
    final s = sleep;
    // A timer that ran out during a pause has done its work.
    if (s is SleepAt && !_now().isBefore(s.time)) _clearSleep();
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
        // Finished elsewhere says nothing about where to go on here.
        final finished = library.progressOf(b.id)?.isFinished ?? false;
        if (!finished && (latest - from).abs() > 5) from = latest;
      }
      from = _rewound(b, from, pause);
    }
    _slept = false;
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
      if (!_wantsPlay) return;
    } else if (from != position.value) {
      await _moveTo(from);
    }
    _pausedAt = null;
    _lastTick = _now();
    await engine.play();
  }

  /// [from], moved back to pick up the thread, but not out of its chapter.
  double _rewound(Book b, double from, Duration pause) {
    // Go back over the part that faded out, and a bit more.
    final seconds = _slept
        ? max(rewindAfterPause(pause), sleepWarning * 1.5)
        : rewindAfterPause(pause);
    final back = seconds * settings.rewind.factor * settings.speedOf(b.id);
    // A timer for the end of a chapter can stop just inside the next one.
    final chapter = b.chapterIndexAt(_slept ? from - 1 : from);
    final floor = b.chapters.isEmpty ? 0.0 : b.chapters[chapter].start;
    return back > 0 && from > floor
        ? (from - back).clamp(floor, from).toDouble()
        : from;
  }

  Future<void> pause() async {
    _wantsPlay = false;
    await engine.pause();
    if (_pausedAt == null && book != null) _pausedAt = _now();
    _recordIfMoved();
    unawaited(sync.flush());
  }

  Future<void> toggle() => playing ? pause() : play();

  double? _boost;
  bool? _shorten;
  void _applySettings() {
    engine.allowRemoteSeek(settings.lockScreenSeek);
    if (boost != _boost) {
      _boost = boost;
      unawaited(engine.setBoost(boost));
    }
    if (settings.shortenPauses != _shorten) {
      _shorten = settings.shortenPauses;
      unawaited(engine.setShortenPauses(settings.shortenPauses));
    }
  }

  /// Moves because the listener, or their pocket, asked for it.
  ///
  /// A [deliberate] jump offers the way back to right here, even soon after
  /// other jumps.
  Future<void> seek(double to, {bool deliberate = false}) async {
    final b = book;
    if (b == null || !_opened) return;
    if (deliberate) _runFrom = null;
    _noteJump(position.value, to.clamp(0, b.duration).toDouble());
    await _moveTo(to);
    notifyListeners();
  }

  /// Remembers the place before a jump. Jumps that follow each other count as
  /// one, so the first place is kept however many buttons were pressed.
  void _noteJump(double from, double to) {
    final now = _now();
    final last = _lastJump;
    _lastJump = now;
    if (_runFrom == null ||
        last == null ||
        now.difference(last) > const Duration(minutes: 2)) {
      _runFrom = from;
      _runNoted = false;
    }
    final start = _runFrom!;
    // Skipping back a sentence or two is not worth a way back.
    final far = (to - start).abs() >= 60;
    if (far && !_runNoted) {
      places = [...places.skip(max(0, places.length - 4)), start];
    } else if (!far && _runNoted) {
      places = places.sublist(0, places.length - 1);
    }
    if (far) {
      _sinceJump = 0;
    } else if (_runNoted) {
      _sinceJump = double.infinity; // Back by hand.
    }
    _runNoted = far;
    settings.setPlaces(book!.id, places);
  }

  /// Goes back to one of [places].
  Future<void> goBackTo(double place) async {
    final b = book;
    if (b == null || !_opened) return;
    places = [...places]..remove(place);
    _runFrom = null;
    _sinceJump = double.infinity;
    settings.setPlaces(b.id, places);
    await _moveTo(place);
    notifyListeners();
  }

  /// Stops offering the way back. The place stays in the history.
  void dismissReturn() {
    _runFrom = null; // Or the next press would offer it again.
    _sinceJump = double.infinity;
    notifyListeners();
  }

  Future<void> _moveTo(double to) async {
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
    _clearSleep();
    sleep = SleepAt(_now().add(d), d);
    notifyListeners();
  }

  void sleepAtChapterEnd() {
    final c = chapter;
    if (c == null) return;
    _clearSleep();
    sleep = SleepAtPosition(c.end);
    notifyListeners();
  }

  void cancelSleep() {
    _clearSleep();
    notifyListeners();
  }

  /// The timer again from the start, or another chapter.
  void extendSleep() {
    switch (sleep) {
      case SleepAt(:final length):
        sleepIn(length);
      case SleepAtPosition(:final position):
        final next = book?.chapters
            .where((c) => c.end > position + .5)
            .firstOrNull;
        _clearSleep();
        // After the last chapter the book ends by itself.
        if (next != null) sleep = SleepAtPosition(next.end);
        notifyListeners();
      case null:
    }
  }

  void _clearSleep() {
    sleep = null;
    unawaited(_shaking?.cancel());
    _shaking = null;
    _setVolume(1);
  }

  void _setVolume(double v) {
    if (v == _volume) return;
    _volume = v;
    unawaited(engine.setVolume(v));
  }

  /// Turns the sound down over the last seconds, and listens for a shake.
  void _windDown() {
    final double left;
    switch (sleep) {
      case SleepAt(:final time):
        left = time.difference(_now()).inMilliseconds / 1000;
      case SleepAtPosition(position: final end):
        left = (end - position.value) / speed;
      case null:
        return;
    }
    if (left > sleepWarning) {
      // Also reached after skipping back.
      _setVolume(1);
      unawaited(_shaking?.cancel());
      _shaking = null;
      return;
    }
    if (settings.sleepShake) {
      _shaking ??= _shakes?.call().listen(
        (_) => extendSleep(),
        onError: (Object _) {}, // A phone without the sensor.
      );
    }
    if (settings.sleepFade) {
      _setVolume((left / sleepWarning).clamp(0, 1).toDouble());
    }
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
        _clearSleep();
        unawaited(engine.pause());
      }
      _recordIfMoved();
      unawaited(sync.flush());
      unawaited(history.save());
    }
    notifyListeners();
  }

  void _onPosition(double p) {
    if (loading || book == null || !playing) return;
    if (p > _errorAt + 5) _retries = 0;
    final s = sleep;
    _setPosition(p);
    if (s is SleepAtPosition && p >= s.position - .3) {
      unawaited(_sleepNow());
    }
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

  Future<void> _sleepNow() async {
    sleep = null;
    _slept = true;
    notifyListeners();
    await pause();
    // Only now, or the last moment would be loud.
    if (sleep == null) _clearSleep();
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
    if (!buffering) history.reach(position.value);
    if (++_sinceFlush >= 15) {
      _sinceFlush = 0;
      unawaited(history.save());
      unawaited(sync.flush());
    }
    final s = sleep;
    if (s is SleepAt && !now.isBefore(s.time)) {
      unawaited(_sleepNow());
    } else {
      _windDown();
    }
  }

  void _recordIfMoved() {
    if (_moved) _record(0);
    _moved = false;
  }

  void _record(num listened) {
    final b = book;
    if (b == null || loading) return;
    if (returnTo != null) {
      _sinceJump += listened;
      if (returnTo == null) notifyListeners();
    }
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
    _clearSleep();
    error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _ticker.cancel();
    _shaking?.cancel();
    settings.removeListener(_applySettings);
    for (final s in _subs) {
      s.cancel();
    }
    position.dispose();
    super.dispose();
  }
}
