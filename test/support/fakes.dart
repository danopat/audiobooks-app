import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audiobooks_app/api/abs_client.dart';
import 'package:audiobooks_app/app.dart';
import 'package:audiobooks_app/data/json_store.dart';
import 'package:audiobooks_app/data/transfers.dart';
import 'package:audiobooks_app/player/audio_engine.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Waits for files being written, so a test can delete its folder.
Future<void> filesWritten() async {
  var quiet = 0;
  for (var i = 0; i < 500 && quiet < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    quiet = JsonStore.pending > 0 ? 0 : quiet + 1;
  }
}

/// Waits for [done], for at most five seconds.
Future<void> waitUntil(bool Function() done) async {
  for (var i = 0; i < 500 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

class FakeEngine implements AudioEngine {
  @override
  final remote = RemoteCommands();
  final _states = StreamController<EngineState>.broadcast(sync: true);
  final _positions = StreamController<double>.broadcast(sync: true);
  final _errors = StreamController<Object>.broadcast(sync: true);
  List<Uri> files = [];
  int loads = 0;
  double speed = 1;
  bool playing = false;
  @override
  double position = 0;
  @override
  Stream<EngineState> get states => _states.stream;
  @override
  Stream<double> get positions => _positions.stream;
  @override
  Stream<Object> get errors => _errors.stream;

  void moveTo(double p) {
    position = p;
    _positions.add(p);
  }

  void fail() {
    _states.add(EngineState(playing: playing, failed: true));
    _errors.add('broken');
  }

  void interrupt() {
    playing = false;
    _states.add(const EngineState());
  }

  void complete() {
    playing = false;
    _states.add(const EngineState(completed: true));
  }

  @override
  Future<void> load({
    required List<Uri> files,
    required List<double> starts,
    required double position,
  }) async {
    loads++;
    this.files = files;
    this.position = position;
  }

  @override
  Future<void> play() async {
    playing = true;
    _states.add(const EngineState(playing: true));
  }

  @override
  Future<void> pause() async {
    if (!playing) return;
    playing = false;
    _states.add(const EngineState());
  }

  @override
  Future<void> seek(double position) async => this.position = position;
  @override
  Future<void> setSpeed(double speed) async => this.speed = speed;
  double boost = 0;
  bool shorten = false;
  @override
  bool get canShortenPauses => true;
  @override
  Future<void> setBoost(double decibels) async => boost = decibels;
  @override
  Future<void> setShortenPauses(bool on) async => shorten = on;
  double volume = 1;
  bool remoteSeek = false;
  @override
  void allowRemoteSeek(bool allow) => remoteSeek = allow;
  @override
  Future<void> setVolume(double volume) async => this.volume = volume;
  @override
  Future<void> stop() => pause();
  @override
  void describe({
    required String id,
    required String title,
    required String chapter,
    required String author,
    required double duration,
    Uri? cover,
  }) {}
}

class MemoryVault implements AccountVault {
  MemoryVault([this.account]);
  Account? account;
  @override
  Future<Account?> read() async => account;
  @override
  Future<void> write(Account? a) async => account = a;
}

const testAccount = Account(
  server: 'http://server',
  userId: 'u1',
  username: 'dan',
  accessToken: 'access-1',
  refreshToken: 'refresh-1',
);

Map<String, dynamic> bookJson(
  String title, {
  String author = 'Someone',
  String series = '',
  double hours = 10,
  int added = 0,
  bool details = false,
  List<String> chapters = const ['One', 'Two', 'Three'],
  String description = '',
}) {
  final id = title.toLowerCase().replaceAll(RegExp('[^a-z]+'), '-');
  final seconds = hours * 3600;
  final part = seconds / chapters.length;
  return {
    'id': id,
    'libraryId': 'lib1',
    'addedAt': added,
    'updatedAt': 1,
    'media': {
      'id': 'media-$id',
      'duration': seconds,
      'numTracks': 2,
      'size': 20,
      'coverPath': null,
      'metadata': {
        'title': title,
        'authorName': author,
        'seriesName': series,
        'narratorName': '',
        'description': description,
      },
      if (details) ...{
        'chapters': [
          for (final (i, c) in chapters.indexed)
            {'title': c, 'start': i * part, 'end': (i + 1) * part},
        ],
        'tracks': [
          for (var i = 0; i < 2; i++)
            {
              'index': i + 1,
              'ino': '${100 + i}',
              'startOffset': i * seconds / 2,
              'duration': seconds / 2,
              'metadata': {'ext': '.mp3', 'size': 10},
            },
        ],
      },
    },
  };
}

/// A small stand-in for Audiobookshelf. Set [down] to lose the connection.
class FakeServer {
  FakeServer({this.books = const [], this.progress = const []});
  List<Map<String, dynamic>> books;
  List<Map<String, dynamic>> progress;
  final sessions = <String, Map<String, dynamic>>{};
  final bookmarks = <Map<String, dynamic>>[];
  Map<String, Object> days = {};
  Map<String, Object> listenedTo = {};
  final log = <String>[];
  String access = 'access-1';
  String refresh = 'refresh-1';
  bool down = false;
  int refreshes = 0;
  int sessionStatus = 200;

  late final http.Client client = MockClient(_handle);

  Future<http.Response> _handle(http.Request r) async {
    if (down) throw http.ClientException('no route');
    final path = r.url.path;
    log.add('${r.method} $path');
    http.Response ok(Object? j) => http.Response.bytes(
      utf8.encode(jsonEncode(j)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
    if (path == '/auth/refresh') {
      if (r.headers['x-refresh-token'] != refresh) {
        return http.Response('', 401);
      }
      refreshes++;
      access = 'access-new-$refreshes';
      refresh = 'refresh-new-$refreshes';
      return ok({
        'user': {
          'id': 'u1',
          'username': 'dan',
          'accessToken': access,
          'refreshToken': refresh,
        },
      });
    }
    if (r.headers['authorization'] != 'Bearer $access') {
      return http.Response('Unauthorized', 401);
    }
    if (path == '/api/libraries') {
      return ok({
        'libraries': [
          {'id': 'lib1', 'name': 'Audiobooks', 'mediaType': 'book'},
          {'id': 'pods', 'name': 'Podcasts', 'mediaType': 'podcast'},
        ],
      });
    }
    if (path == '/api/libraries/lib1/items') return ok({'results': books});
    if (path == '/api/me') {
      return ok({'mediaProgress': progress, 'bookmarks': bookmarks});
    }
    if (path == '/api/me/listening-stats') {
      return ok({
        'totalTime': 90000,
        'today': 2400,
        'days': days,
        'items': listenedTo,
      });
    }
    if (path.startsWith('/api/me/progress/')) {
      final p = progress
          .where((p) => p['libraryItemId'] == path.split('/').last)
          .firstOrNull;
      return p == null ? http.Response('', 404) : ok(p);
    }
    if (path.startsWith('/api/me/item/listening-sessions/')) {
      final id = path.split('/').last;
      return ok({
        'sessions': [
          for (final s in sessions.values)
            if (s['libraryItemId'] == id) s,
        ],
      });
    }
    if (path.endsWith('/bookmark')) {
      final b = jsonDecode(r.body) as Map<String, dynamic>;
      bookmarks
        ..removeWhere((x) => x['time'] == b['time'])
        ..add({...b, 'libraryItemId': path.split('/')[4]});
      return ok(b);
    }
    if (path == '/api/session/local') {
      if (sessionStatus != 200) return http.Response('no', sessionStatus);
      final s = jsonDecode(r.body) as Map<String, dynamic>;
      sessions['${s['id']}'] = s;
      return http.Response('OK', 200);
    }
    if (path.endsWith('/play')) {
      return ok({
        'id': 'stream-${log.where((l) => l.endsWith('/play')).length}',
        'audioTracks': [
          {'index': 1},
          {'index': 2},
        ],
      });
    }
    if (path.contains('/file/')) return http.Response('0123456789', 200);
    if (path.startsWith('/api/items/')) {
      final b = books.where((b) => b['id'] == path.split('/').last).firstOrNull;
      return b == null ? http.Response('', 404) : ok(b);
    }
    return http.Response('', 404);
  }
}

/// Stands in for the phone's download service. It outlives a [Downloads], as
/// the real one outlives the app.
class FakeTransfers implements Transfers {
  FakeTransfers(this.root);
  final Directory root;
  final _events = StreamController<TransferEvent>.broadcast();
  final queued = <(String, int), TransferRequest>{};
  int added = 0;
  @override
  Stream<TransferEvent> get events => _events.stream;
  @override
  Future<void> start() async {}
  @override
  Future<bool> add(List<TransferRequest> files) async {
    added += files.length;
    for (final f in files) {
      queued[(f.bookId, f.track)] = f;
    }
    return true;
  }

  void finish(String book, int track, {String content = '0123456789'}) {
    final f = queued.remove((book, track))!;
    File('${root.path}/${f.folder}/${f.filename}')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    _events.add(TransferEvent(book, track, TransferState.complete));
  }

  void fail(String book, int track, int? status, {bool stillListed = false}) {
    if (!stillListed) queued.remove((book, track));
    _events.add(
      TransferEvent(book, track, TransferState.failed, status: status),
    );
  }

  void progress(String book, int track, double f) => _events.add(
    TransferEvent(book, track, TransferState.running, fraction: f),
  );

  @override
  Future<Set<(String, int)>> active() async => queued.keys.toSet();
  @override
  Future<void> cancel(String bookId) async =>
      queued.removeWhere((k, _) => k.$1 == bookId);
  @override
  Future<void> cancelAll() async => queued.clear();
}
