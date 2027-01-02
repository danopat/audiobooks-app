import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart' as svc;
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

class EngineState {
  const EngineState({
    this.playing = false,
    this.buffering = false,
    this.completed = false,
    this.failed = false,
  });
  final bool playing;
  final bool buffering;
  final bool completed;

  /// Whether playback stopped because of an error rather than a request.
  final bool failed;
}

/// What the lock screen, headphones and car can ask for.
class RemoteCommands {
  final _ready = Completer<void>();

  /// Done once the app has started, signed in or not.
  Future<void> get ready => _ready.future;
  void markReady() {
    if (!_ready.isCompleted) _ready.complete();
  }

  Future<void> Function()? play;
  Future<void> Function()? pause;
  Future<void> Function()? back;
  Future<void> Function()? forward;
  Future<void> Function(double position)? seek;
}

/// Plays a list of files as one book. Positions are seconds into the book.
abstract class AudioEngine {
  RemoteCommands get remote;
  Stream<EngineState> get states;
  Stream<double> get positions;
  Stream<Object> get errors;
  double get position;

  Future<void> load({
    required List<Uri> files,
    required List<double> starts,
    required double position,
  });
  Future<void> play();
  Future<void> pause();
  Future<void> seek(double position);
  Future<void> setSpeed(double speed);

  /// From 0 to 1, on top of the phone's own volume.
  Future<void> setVolume(double volume);
  Future<void> stop();

  /// Makes quiet recordings louder, by 0 to 12 decibels.
  Future<void> setBoost(double decibels);

  /// Whether this phone can play less of the silence between sentences.
  bool get canShortenPauses;
  Future<void> setShortenPauses(bool on);

  /// Whether the bar on the lock screen can be dragged.
  void allowRemoteSeek(bool allow);

  /// Shows what is playing on the lock screen.
  void describe({
    required String id,
    required String title,
    required String chapter,
    required String author,
    required double duration,
    Uri? cover,
  });
}

/// Passes the buttons on the lock screen and headphones to the app, which
/// applies its own rules, such as rewinding a little after a long pause.
class _RemoteHandler extends svc.BaseAudioHandler {
  final remote = RemoteCommands();

  /// Shows playback as on while a book is being opened. Android only lets an
  /// app that was closed keep running if it says so within seconds.
  void Function(bool)? onStarting;

  @override
  Future<void> play() async {
    onStarting?.call(true);
    try {
      await remote.ready;
      await remote.play?.call();
    } finally {
      onStarting?.call(false);
    }
  }

  @override
  Future<void> pause() async => remote.pause?.call();
  @override
  Future<void> seek(Duration position) async =>
      remote.seek?.call(position.inMilliseconds / 1000);
  @override
  Future<void> rewind() async => remote.back?.call();
  @override
  Future<void> fastForward() async => remote.forward?.call();
  @override
  Future<void> skipToPrevious() async => remote.back?.call();
  @override
  Future<void> skipToNext() async => remote.forward?.call();
  @override
  Future<void> stop() async {
    await remote.pause?.call();
    await super.stop();
  }

  @override
  Future<void> onTaskRemoved() async {
    if (!playbackState.value.playing) await stop();
  }
}

class JustAudioEngine implements AudioEngine {
  JustAudioEngine._(this._handler) {
    _player.playbackEventStream.listen(
      (_) => _broadcast(),
      onError: (Object e, StackTrace _) {},
    );
    _player.playingStream.listen((_) => _broadcast());
    _player.speedStream.listen((_) => _broadcast());
    _handler.onStarting = (on) {
      _starting = on;
      _broadcast();
    };
  }

  static Future<JustAudioEngine> start() async {
    final session = await AudioSession.instance;
    // Speech settings pause for other sounds instead of playing under them.
    await session.configure(const AudioSessionConfiguration.speech());
    final handler = await svc.AudioService.init(
      builder: _RemoteHandler.new,
      config: const svc.AudioServiceConfig(
        androidNotificationChannelId: 'com.danopat.audiobooks_app.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: true,
        androidNotificationIcon: 'drawable/notification_icon',
        rewindInterval: Duration(seconds: 15),
        fastForwardInterval: Duration(seconds: 30),
      ),
    );
    return JustAudioEngine._(handler);
  }

  final _RemoteHandler _handler;
  final _loudness = AndroidLoudnessEnhancer();
  late final _player = AudioPlayer(
    audioPipeline: AudioPipeline(
      androidAudioEffects: [if (Platform.isAndroid) _loudness],
    ),
  );
  static const _sound = MethodChannel('com.danopat.audiobooks_app/sound');
  final _states = StreamController<EngineState>.broadcast();
  List<double> _starts = const [0];
  bool _starting = false;
  bool _remoteSeek = false;

  @override
  void allowRemoteSeek(bool allow) {
    if (allow == _remoteSeek) return;
    _remoteSeek = allow;
    _broadcast();
  }

  @override
  RemoteCommands get remote => _handler.remote;
  @override
  Stream<EngineState> get states => _states.stream;
  @override
  Stream<Object> get errors => _player.errorStream;
  @override
  Stream<double> get positions => _player
      .createPositionStream(
        minPeriod: const Duration(milliseconds: 200),
        maxPeriod: const Duration(milliseconds: 500),
      )
      .map((_) => position);

  @override
  double get position {
    final i = _player.currentIndex ?? 0;
    return (i < _starts.length ? _starts[i] : 0) +
        _player.position.inMilliseconds / 1000;
  }

  static Duration _d(double s) => Duration(milliseconds: (s * 1000).round());

  int _indexAt(double position) {
    for (var i = _starts.length - 1; i > 0; i--) {
      if (position >= _starts[i]) return i;
    }
    return 0;
  }

  @override
  Future<void> load({
    required List<Uri> files,
    required List<double> starts,
    required double position,
  }) async {
    await _player.pause();
    _starts = starts;
    final i = _indexAt(position);
    await _player.setAudioSources(
      [for (final f in files) AudioSource.uri(f)],
      initialIndex: i,
      initialPosition: _d(position - starts[i]),
    );
  }

  // The player's own play() only finishes when playback does.
  @override
  Future<void> play() async => unawaited(_player.play());
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> stop() async {
    await _player.stop();
    await _handler.stop();
  }

  @override
  Future<void> seek(double position) {
    final i = _indexAt(position);
    return _player.seek(_d(position - _starts[i]), index: i);
  }

  @override
  Future<void> setSpeed(double speed) => _player.setSpeed(speed);
  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> setBoost(double decibels) async {
    try {
      if (Platform.isAndroid) {
        await _loudness.setTargetGain(decibels);
        await _loudness.setEnabled(decibels > 0);
      } else {
        await _sound.invokeMethod<void>('boost', decibels);
      }
    } on PlatformException {
      // Some phones have no such effect. The book plays as recorded.
    }
  }

  // The iPhone's player has nothing like it.
  @override
  bool get canShortenPauses => Platform.isAndroid;
  @override
  Future<void> setShortenPauses(bool on) async {
    if (canShortenPauses) await _player.setSkipSilenceEnabled(on);
  }

  @override
  void describe({
    required String id,
    required String title,
    required String chapter,
    required String author,
    required double duration,
    Uri? cover,
  }) => _handler.mediaItem.add(
    svc.MediaItem(
      id: id,
      title: title,
      album: title,
      artist: chapter.isEmpty ? author : chapter,
      duration: _d(duration),
      artUri: cover,
    ),
  );

  void _broadcast() {
    final s = _player.processingState;
    final playing = _player.playing;
    _states.add(
      EngineState(
        playing: playing && s != ProcessingState.completed,
        buffering:
            s == ProcessingState.loading || s == ProcessingState.buffering,
        completed: s == ProcessingState.completed,
        failed: s == ProcessingState.idle,
      ),
    );
    _handler.playbackState.add(
      svc.PlaybackState(
        controls: [
          svc.MediaControl.rewind,
          playing || _starting ? svc.MediaControl.pause : svc.MediaControl.play,
          svc.MediaControl.fastForward,
        ],
        systemActions: {if (_remoteSeek) svc.MediaAction.seek},
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (s) {
          ProcessingState.idle when _starting =>
            svc.AudioProcessingState.loading,
          ProcessingState.idle => svc.AudioProcessingState.idle,
          ProcessingState.loading => svc.AudioProcessingState.loading,
          ProcessingState.buffering => svc.AudioProcessingState.buffering,
          ProcessingState.ready => svc.AudioProcessingState.ready,
          ProcessingState.completed => svc.AudioProcessingState.completed,
        },
        playing: playing || _starting,
        updatePosition: _d(position),
        speed: _player.speed,
      ),
    );
  }
}
