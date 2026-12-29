import 'dart:math';

import 'package:sensors_plus/sensors_plus.dart';

/// Finds shakes in how hard the phone is being moved. Takes three hard
/// movements within a second, so turning over in bed or putting the phone
/// down does not count.
class ShakeDetector {
  static const _hard = 12.0; // m/s², without gravity
  final _hits = <DateTime>[];

  bool add(double force, DateTime at) {
    if (force < _hard) return false;
    // One movement gives several readings.
    if (_hits.isNotEmpty &&
        at.difference(_hits.last) < const Duration(milliseconds: 120)) {
      return false;
    }
    _hits
      ..removeWhere((h) => at.difference(h) > const Duration(seconds: 1))
      ..add(at);
    if (_hits.length < 3) return false;
    _hits.clear();
    return true;
  }
}

/// Gives an event for each shake. Uses the sensor only while listened to.
Stream<void> phoneShakes() {
  final detector = ShakeDetector();
  return userAccelerometerEventStream(
    samplingPeriod: SensorInterval.gameInterval,
  ).where(
    (e) =>
        detector.add(sqrt(e.x * e.x + e.y * e.y + e.z * e.z), DateTime.now()),
  );
}
