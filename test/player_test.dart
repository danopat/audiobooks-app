import 'dart:io';

import 'package:audiobooks_app/api/abs_client.dart';
import 'package:audiobooks_app/api/models.dart';
import 'package:audiobooks_app/data/downloads.dart';
import 'package:audiobooks_app/data/json_store.dart';
import 'package:audiobooks_app/data/library_store.dart';
import 'package:audiobooks_app/data/progress_sync.dart';
import 'package:audiobooks_app/data/settings.dart';
import 'package:audiobooks_app/player/player_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late FakeServer server;
  late FakeEngine engine;
  late PlayerController player;
  late Downloads downloads;
  late FakeTransfers transfers;
  late ProgressSync sync;
  var now = DateTime(2026, 12, 29, 20);

  // Three chapters of 1200 seconds over two files.
  final dracula = bookJson('Dracula', hours: 1, details: true);
  final emma = bookJson('Emma', hours: 1, details: true);
  Map<String, dynamic> progress(double at, {int minutesAgo = 60}) => {
    'libraryItemId': 'dracula',
    'currentTime': at,
    'duration': 3600,
    'isFinished': false,
    'lastUpdate': now
        .subtract(Duration(minutes: minutesAgo))
        .millisecondsSinceEpoch,
  };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 12, 29, 20);
    dir = Directory.systemTemp.createTempSync('abs');
    server = FakeServer(books: [dracula, emma], progress: [progress(1300)]);
    engine = FakeEngine();
    final client = AbsClient(testAccount, httpClient: server.client);
    final store = JsonStore(dir);
    transfers = FakeTransfers(dir);
    downloads = Downloads(client, store, transfers, dir);
    await downloads.load();
    sync = ProgressSync(client, store, now: () => now);
    player = PlayerController(
      engine: engine,
      client: client,
      library: LibraryStore(client, store),
      downloads: downloads,
      sync: sync,
      settings: Settings(await SharedPreferences.getInstance()),
      now: () => now,
    );
  });
  tearDown(() async {
    player.dispose();
    await downloads.close();
    await sync.flush();
    dir.deleteSync(recursive: true);
  });

  void listen(int seconds) {
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      engine.moveTo(engine.position + 1);
      player.tick();
    }
  }

  final book = Book.fromJson(dracula);

  test(
    'resumes where the server left off and streams without a token',
    () async {
      await player.open(book);
      expect(engine.position, 1300);
      expect(engine.playing, isTrue);
      expect(player.chapterIndex, 1);
      expect(
        '${engine.files.first}',
        'http://server/public/session/stream-1/track/1',
      );
    },
  );

  test('reports the position and the time listened', () async {
    await player.open(book);
    listen(20);
    await player.pause();
    await sync.flush();
    final s = server.sessions.values.single;
    expect(s['currentTime'], 1320);
    expect(s['timeListening'], closeTo(20, .01));
  });

  test('opening a book without playing reports nothing', () async {
    await player.open(book, autoplay: false);
    await player.open(Book.fromJson(emma), autoplay: false);
    await sync.flush();
    expect(server.sessions, isEmpty);
  });

  test('follows a position from another device after a pause', () async {
    await player.open(book);
    listen(5);
    await player.pause();
    now = now.add(const Duration(minutes: 3));
    server.progress = [progress(2500, minutesAgo: 1)];
    await player.play();
    expect(engine.position, 2497); // and back 3 seconds to pick up the thread
  });

  test('rewinding after a pause stays in the chapter', () async {
    await player.open(book);
    await player.seek(1205);
    await player.pause();
    now = now.add(const Duration(hours: 2));
    await player.play();
    expect(engine.position, 1200);
  });

  test('sleeps after a time', () async {
    await player.open(book);
    player.sleepIn(const Duration(seconds: 10));
    listen(9);
    expect(player.playing, isTrue);
    listen(1);
    expect(player.playing, isFalse);
    expect(player.sleep, isNull);
  });

  test('sleeps at the end of the chapter, also after a skip', () async {
    await player.open(book);
    player.sleepAtChapterEnd();
    await player.goToChapter(0);
    engine.moveTo(1199.9);
    expect(player.playing, isFalse);
  });

  test('a lost stream is reopened once, then reported', () async {
    await player.open(book);
    engine.fail();
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(engine.loads, 2);
    expect(player.playing, isTrue);
    server.down = true;
    engine.fail();
    await pumpEventQueue();
    expect(player.playing, isFalse);
    expect(player.error, isNotNull);
    server.down = false;
    await player.play();
    expect(player.error, isNull);
    expect(player.playing, isTrue);
  });

  test('a phone call pauses without starting again by itself', () async {
    await player.open(book);
    engine.interrupt();
    expect(player.playing, isFalse);
    engine.fail();
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(player.playing, isFalse);
  });

  test(
    'finishing a book reports its end, and playing again restarts',
    () async {
      await player.open(book, at: 3590);
      listen(9);
      engine.complete();
      await sync.flush();
      expect(server.sessions.values.last['currentTime'], 3600);
      await player.play();
      expect(engine.position, 0);
    },
  );

  test('a downloaded book plays offline', () async {
    await downloads.download(book);
    transfers
      ..finish('dracula', 1)
      ..finish('dracula', 2);
    await pumpEventQueue(times: 200);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    server.down = true;
    await player.open(book);
    expect(player.error, isNull);
    expect(engine.files.first.scheme, 'file');
  });

  test('a failed opening can be tried again', () async {
    server.down = true;
    await player.open(book);
    expect(player.error, contains("Can't reach"));
    server.down = false;
    await player.play();
    expect(player.error, isNull);
    expect(engine.playing, isTrue);
  });

  test('keeps a speed for each book', () async {
    await player.open(book);
    await player.setSpeed(1.5);
    await player.open(Book.fromJson(emma));
    expect(engine.speed, 1);
    await player.open(book);
    expect(engine.speed, 1.5);
  });
}
