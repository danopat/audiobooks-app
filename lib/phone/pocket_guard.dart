import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../app.dart';

/// Turns the screen off while something covers the front of the phone, as in
/// a pocket, so nothing there can press a button. The phone does this itself
/// during calls. Only while a book is open and the app is in front.
class PocketGuard with WidgetsBindingObserver {
  PocketGuard(this._model, {MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('com.danopat.audiobooks_app/pocket');
  final AppModel _model;
  final MethodChannel _channel;
  UserSession? _session;
  bool _inFront = true;
  bool? _sent;

  void start() {
    final binding = WidgetsBinding.instance..addObserver(this);
    final state = binding.lifecycleState;
    _inFront = state == null || state == AppLifecycleState.resumed;
    _model.addListener(_attach);
    _model.settings.addListener(update);
    _attach();
  }

  void _attach() {
    final s = _model.session;
    if (s != _session) {
      _session?.player.removeListener(update);
      _session = s;
      s?.player.addListener(update);
    }
    update();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Notifications pulled down over the app leave it `inactive`.
    if (state == AppLifecycleState.inactive) return;
    _inFront = state == AppLifecycleState.resumed;
    // Android may have made a new window, which knows nothing yet.
    if (_inFront) _sent = null;
    update();
  }

  void update() {
    final on =
        _inFront &&
        _model.settings.pocketGuard &&
        _session?.player.book != null;
    if (on == _sent) return;
    _sent = on;
    unawaited(_send(on));
  }

  Future<void> _send(bool on) async {
    try {
      await _channel.invokeMethod<void>('guard', on);
    } on MissingPluginException {
      _sent = null; // No window yet, as when started from the widget.
    } on PlatformException {
      // A phone without the sensor.
    }
  }
}
