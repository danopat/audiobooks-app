import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// Small JSON files in the app's private folder. Writes to one file are
/// queued and swapped in whole, so a crash never leaves half a file.
class JsonStore {
  JsonStore(this.dir);
  final Directory dir;
  final _queue = <String, Future<void>>{};

  /// Writes not on disk yet, in all stores.
  @visibleForTesting
  static int pending = 0;

  File _file(String name) => File(p.join(dir.path, '$name.json'));

  Future<dynamic> read(String name) async {
    try {
      return jsonDecode(await _file(name).readAsString());
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> write(String name, Object? value) {
    final text = jsonEncode(value);
    final before = _queue[name] ?? Future<void>.value();
    return _queue[name] = () async {
      pending++;
      try {
        // One failed write, as on a full disk, must not stop later ones.
        await before.catchError((Object _) {});
        final file = _file(name);
        await file.parent.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(file.path);
      } finally {
        pending--;
      }
    }();
  }

  Future<void> clear() async {
    await Future.wait([
      for (final w in _queue.values) w.catchError((Object _) {}),
    ]);
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
