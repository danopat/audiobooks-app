import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// How far to go back when resuming after a pause.
enum RewindAfterPause {
  off('Off', 0),
  little('A little', .5),
  normal('Normal', 1),
  more('More', 2);

  const RewindAfterPause(this.label, this.factor);
  final String label;
  final double factor;
}

/// Choices kept on this device.
class Settings extends ChangeNotifier {
  Settings(this._prefs) {
    _speeds = (jsonDecode(_prefs.getString('speeds') ?? '{}') as Map)
        .cast<String, num>();
    _boosts = (jsonDecode(_prefs.getString('boosts') ?? '{}') as Map)
        .cast<String, num>();
    if (_prefs.getString('deviceId') == null) {
      _prefs.setString('deviceId', const Uuid().v4());
    }
  }

  final SharedPreferences _prefs;
  late final Map<String, num> _speeds;
  late final Map<String, num> _boosts;

  int get skipBack => _prefs.getInt('skipBack') ?? 15;
  int get skipForward => _prefs.getInt('skipForward') ?? 30;
  RewindAfterPause get rewind =>
      RewindAfterPause.values.asNameMap()[_prefs.getString('rewind')] ??
      RewindAfterPause.normal;

  /// Whether the sleep timer turns the sound down before it stops.
  bool get sleepFade => _prefs.getBool('sleepFade') ?? true;
  bool get sleepShake => _prefs.getBool('sleepShake') ?? true;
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

  /// How much louder than recorded a book plays, in decibels.
  double boostOf(String? bookId) => (_boosts[bookId] ?? 0).toDouble();
  void setBoost(String? bookId, double boost) {
    if (bookId == null) return;
    _boosts[bookId] = boost;
    _set(() => _prefs.setString('boosts', jsonEncode(_boosts)));
  }

  bool get shortenPauses => _prefs.getBool('shortenPauses') ?? false;
  void setShortenPauses(bool v) =>
      _set(() => _prefs.setBool('shortenPauses', v));

  /// Whether the next book of a series downloads by itself.
  bool get downloadNext => _prefs.getBool('downloadNext') ?? true;
  void setDownloadNext(bool v) => _set(() => _prefs.setBool('downloadNext', v));

  /// Whether the download of a finished book is removed by itself.
  bool get removeFinished => _prefs.getBool('removeFinished') ?? true;
  void setRemoveFinished(bool v) =>
      _set(() => _prefs.setBool('removeFinished', v));

  void setDefaultSpeed(double v) => _set(() => _prefs.setDouble('speed', v));
  void setSkipBack(int v) => _set(() => _prefs.setInt('skipBack', v));
  void setSkipForward(int v) => _set(() => _prefs.setInt('skipForward', v));

  /// Whether the screen goes off while the phone is covered.
  bool get pocketGuard => _prefs.getBool('pocketGuard') ?? true;

  /// Whether the bar on the lock screen can be dragged.
  bool get lockScreenSeek => _prefs.getBool('lockScreenSeek') ?? false;
  void setPocketGuard(bool v) => _set(() => _prefs.setBool('pocketGuard', v));
  void setLockScreenSeek(bool v) =>
      _set(() => _prefs.setBool('lockScreenSeek', v));

  /// Where the listener was before jumping around in the open book.
  List<double> placesOf(String bookId) {
    final s = _prefs.getStringList('places');
    return s == null || s.isEmpty || s.first != bookId
        ? []
        : [for (final p in s.skip(1)) ?double.tryParse(p)];
  }

  void setPlaces(String bookId, List<double> places) =>
      _prefs.setStringList('places', [bookId, for (final p in places) '$p']);

  void setRewind(RewindAfterPause v) =>
      _set(() => _prefs.setString('rewind', v.name));
  void setSleepFade(bool v) => _set(() => _prefs.setBool('sleepFade', v));
  void setSleepShake(bool v) => _set(() => _prefs.setBool('sleepShake', v));

  void _set(void Function() f) {
    f();
    notifyListeners();
  }

  /// How the server tells this device apart from the person's others.
  Map<String, dynamic> get device => {
    'deviceId': _prefs.getString('deviceId'),
    'clientName': 'Audiobooks app',
    'clientVersion': '0.5.0',
    'manufacturer': '',
    'model': Platform.isIOS
        ? 'iPhone'
        : Platform.isAndroid
        ? 'Android'
        : Platform.operatingSystem,
  };
}
