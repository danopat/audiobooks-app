import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Small JSON files in the app's private folder. Writes to one file are
/// queued and swapped in whole, so a crash never leaves half a file.
class JsonStore {
  JsonStore(this.dir);
  final Directory dir;
  final _queue = <String, Future<void>>{};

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
    return _queue[name] = (_queue[name] ?? Future.value()).then((_) async {
      final file = _file(name);
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(file.path);
    });
  }

  Future<void> clear() async {
    await Future.wait(_queue.values);
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
