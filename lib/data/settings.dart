import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Choices kept on this device.
class Settings extends ChangeNotifier {
  Settings(this._prefs) {
    _speeds = (jsonDecode(_prefs.getString('speeds') ?? '{}') as Map)
        .cast<String, num>();
    if (_prefs.getString('deviceId') == null) {
      _prefs.setString('deviceId', const Uuid().v4());
    }
  }

  final SharedPreferences _prefs;
  late final Map<String, num> _speeds;

  int get skipBack => _prefs.getInt('skipBack') ?? 15;
  int get skipForward => _prefs.getInt('skipForward') ?? 30;
  double get defaultSpeed => _prefs.getDouble('speed') ?? 1;

  /// A book keeps the speed it was last played at.
  double speedOf(String? bookId) =>
      (_speeds[bookId] ?? defaultSpeed).toDouble();

  void setSpeed(String? bookId, double speed) {
    if (bookId == null) return;
    _speeds[bookId] = speed;
    _prefs.setString('speeds', jsonEncode(_speeds));
    notifyListeners();
  }

  void setDefaultSpeed(double v) => _set(() => _prefs.setDouble('speed', v));
  void setSkipBack(int v) => _set(() => _prefs.setInt('skipBack', v));
  void setSkipForward(int v) => _set(() => _prefs.setInt('skipForward', v));

  void _set(void Function() f) {
    f();
    notifyListeners();
  }

  /// How the server tells this device apart from the person's others.
  Map<String, dynamic> get device => {
    'deviceId': _prefs.getString('deviceId'),
    'clientName': 'Audiobooks app',
    'clientVersion': '0.2.0',
    'manufacturer': '',
    'model': Platform.isIOS
        ? 'iPhone'
        : Platform.isAndroid
        ? 'Android'
        : Platform.operatingSystem,
  };
}
