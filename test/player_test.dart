import 'dart:async';
import 'dart:io';

import 'package:audiobooks_app/api/abs_client.dart';
import 'package:audiobooks_app/api/models.dart';
import 'package:audiobooks_app/data/downloads.dart';
import 'package:audiobooks_app/data/history.dart';
import 'package:audiobooks_app/data/json_store.dart';
import 'package:audiobooks_app/data/library_store.dart';
import 'package:audiobooks_app/data/progress_sync.dart';
import 'package:audiobooks_app/data/settings.dart';
import 'package:audiobooks_app/player/player_controller.dart';
import 'package:audiobooks_app/player/shake.dart';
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
  late Settings settings;
  late History history;
  late StreamController<void> shakes;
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
    sync = ProgressSync(
      client,
      store,
      device: const {'deviceId': 'this-phone'},
      now: () => now,
    );
    settings = Settings(await SharedPreferences.getInstance());
    shakes = StreamController<void>.broadcast(sync: true);
    player = PlayerController(
      engine: engine,
      client: client,
      library: LibraryStore(client, store),
      downloads: downloads,
      sync: sync,
      settings: settings,
      history: history = History(
        client,
        store,
        deviceId: 'this-phone',
        now: () => now,
      ),
      shakes: () => shakes.stream,
      now: () => now,
    );
  });
  tearDown(() async {
    player.dispose();
    await downloads.close();
    await sync.flush();
    await filesWritten();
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
      expect(engine.position, 1280); // 20 seconds back after an hour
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
    expect(s['currentTime'], 1300);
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

  test('rewinding can be turned up or off', () async {
    settings.setRewind(RewindAfterPause.off);
    await player.open(book);
    expect(engine.position, 1300);
    settings.setRewind(RewindAfterPause.more);
    await player.pause();
    now = now.add(const Duration(minutes: 6));
    await player.play();
    expect(engine.position, 1280);
  });

  test('play with nothing open resumes the last book', () async {
    await player.library.refresh();
    await engine.remote.play!();
    expect(player.book!.id, 'dracula');
    expect(engine.playing, isTrue);
  });

  test('the sound fades before the timer stops, and comes back', () async {
    await player.open(book);
    player.sleepIn(const Duration(seconds: 60));
    listen(30);
    expect(engine.volume, 1);
    listen(15);
    expect(engine.volume, closeTo(.5, .01));
    listen(15);
    await pumpEventQueue();
    expect(player.playing, isFalse);
    expect(engine.volume, 1);
    final stoppedAt = engine.position;
    // Goes back over what faded out, even right away.
    await player.play();
    expect(engine.position, stoppedAt - 45);
    expect(engine.volume, 1);
  });

  test('a shake starts the timer again, only near its end', () async {
    await player.open(book);
    player.sleepIn(const Duration(seconds: 60));
    listen(10);
    expect(shakes.hasListener, isFalse);
    listen(30);
    expect(shakes.hasListener, isTrue);
    shakes.add(null);
    expect(engine.volume, 1);
    expect(shakes.hasListener, isFalse);
    listen(59);
    expect(player.playing, isTrue);
    listen(1);
    expect(player.playing, isFalse);
  });

  test('a shake at the end of a chapter allows one more', () async {
    await player.open(book);
    player.sleepAtChapterEnd(); // at 2400
    engine.moveTo(2385);
    listen(1);
    shakes.add(null);
    expect((player.sleep! as SleepAtPosition).position, 3600);
    await player.goToChapter(1);
    expect((player.sleep! as SleepAtPosition).position, 2400);
  });

  test('a timer that ran out during a pause does not stop playback', () async {
    await player.open(book);
    player.sleepIn(const Duration(minutes: 10));
    await player.pause();
    now = now.add(const Duration(minutes: 20));
    await player.play();
    listen(3);
    expect(player.playing, isTrue);
    expect(player.sleep, isNull);
  });

  test('only repeated hard movement is a shake', () {
    final d = ShakeDetector();
    final t = DateTime(2026);
    DateTime ms(int m) => t.add(Duration(milliseconds: m));
    expect(
      [d.add(20, ms(0)), d.add(20, ms(20)), d.add(20, ms(40))],
      [false, false, false],
    );
    expect(
      [d.add(20, ms(300)), d.add(4, ms(450)), d.add(20, ms(600))],
      [false, false, true],
    );
    expect(
      [d.add(20, ms(5000)), d.add(20, ms(7000)), d.add(20, ms(9000))],
      [false, false, false],
    );
  });

  test('a run of stray presses leaves one way back', () async {
    await player.open(book); // at 1280
    await player.forward();
    expect(player.returnTo, isNull); // half a minute is no jump
    now = now.add(const Duration(seconds: 50));
    await player.goToChapter(2);
    await player.seek(3500);
    expect(player.returnTo, 1280);
    expect(player.places, [1280]);
    await player.goBackTo(1280);
    expect(engine.position, 1280);
    expect(player.returnTo, isNull);
    expect(player.places, isEmpty);
  });

  test('a small skip later keeps the way back, dismissing ends it', () async {
    await player.open(book);
    await player.goToChapter(2);
    now = now.add(const Duration(minutes: 5));
    await player.back();
    expect(player.returnTo, 1280);
    player.dismissReturn();
    await player.back();
    expect(player.returnTo, isNull);
    expect(player.places, [1280]);
  });

  test('a book never started offers no way back', () async {
    await player.open(Book.fromJson(emma), at: 2400);
    expect(player.returnTo, isNull);
  });

  test('pausing while a book opens keeps it quiet', () async {
    final opening = player.open(book);
    while (!player.loading) {
      await Future<void>.value();
    }
    expect(player.loading, isTrue);
    await player.pause();
    await opening;
    expect(engine.playing, isFalse);
    await player.play();
    expect(engine.playing, isTrue);
  });

  test('a book finished on another device stays where it is here', () async {
    await player.open(book);
    await player.pause();
    now = now.add(const Duration(minutes: 3));
    server.progress = [
      {...progress(3600, minutesAgo: 1), 'isFinished': true},
    ];
    await player.play();
    expect(engine.position, 1277);
  });

  test('the way back lasts, also after opening the book again', () async {
    await player.open(book);
    await player.goToChapter(0);
    listen(599);
    expect(player.returnTo, 1280);
    listen(2);
    expect(player.returnTo, isNull);
    expect(player.places, [1280]);
    await player.close();
    await player.open(book);
    expect(player.places, [1280]);
  });

  test('starting at a chapter remembers the saved place', () async {
    await player.library.refresh();
    await player.open(book, at: 0);
    expect(player.returnTo, 1300);
  });

  test('the lock screen bar moves nothing unless allowed', () async {
    await player.open(book);
    expect(engine.remoteSeek, isFalse);
    await engine.remote.seek!(3000);
    expect(engine.position, 1280);
    settings.setLockScreenSeek(true);
    expect(engine.remoteSeek, isTrue);
    await engine.remote.seek!(3000);
    expect(engine.position, 3000);
    expect(player.returnTo, 1280);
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
    await waitUntil(() => downloads.isDownloaded('dracula'));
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

  test('history keeps the place before every jump', () async {
    await player.open(book); // at 1280
    listen(60);
    await player.back(); // 15 seconds: still the same stretch
    listen(40);
    await player.seek(3000);
    listen(4); // noticed at once
    await player.goBackTo(1365);
    listen(30);
    await player.seek(100);
    listen(20);
    expect(
      [for (final s in history.here) (s.from, s.to)],
      [(101, 120), (1366, 1395), (1281, 1365)],
    );
  });

  test('history survives a restart and adds other devices', () async {
    await player.open(book);
    listen(30);
    await player.pause();
    server.sessions['other'] = {
      'libraryItemId': 'dracula',
      'deviceInfo': {'deviceId': 'tablet'},
      'startTime': 10,
      'currentTime': 500,
      'timeListening': 490,
      'startedAt': 1000,
      'updatedAt': 491000,
    };
    server.sessions['mine'] = {
      ...server.sessions['other']!,
      'deviceInfo': {'deviceId': 'this-phone'},
    };
    await filesWritten();
    final again = History(
      AbsClient(testAccount, httpClient: server.client),
      JsonStore(dir),
      deviceId: 'this-phone',
      now: () => now,
    );
    await again.open('dracula');
    expect(again.here.single.to, 1310);
    final other = await again.elsewhere('dracula');
    expect(other.single.to, 500);
  });

  test('louder voices belong to one book', () async {
    await player.open(book);
    player.setBoost(8);
    expect(engine.boost, 8);
    await player.open(Book.fromJson(emma));
    expect(engine.boost, 0);
    await player.open(book);
    expect(engine.boost, 8);
    settings.setShortenPauses(true);
    expect(engine.shorten, isTrue);
  });
}
