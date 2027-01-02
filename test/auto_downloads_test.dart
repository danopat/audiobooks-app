import 'dart:io';

import 'package:audiobooks_app/api/abs_client.dart';
import 'package:audiobooks_app/data/auto_downloads.dart';
import 'package:audiobooks_app/data/downloads.dart';
import 'package:audiobooks_app/data/history.dart';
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
  late FakeTransfers phone;
  late Settings settings;
  late LibraryStore library;
  late Downloads downloads;
  late PlayerController player;
  late AutoDownloads auto;
  var now = DateTime.now();

  Map<String, dynamic> progress(
    String id,
    double at, {
    bool finished = false,
    int hoursAgo = 1,
  }) => {
    'libraryItemId': id,
    'currentTime': at,
    'duration': 36000,
    'isFinished': finished,
    'lastUpdate': DateTime.now()
        .subtract(Duration(hours: hoursAgo))
        .millisecondsSinceEpoch,
  };

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    now = DateTime.now();
    dir = Directory.systemTemp.createTempSync('abs');
    server = FakeServer(
      books: [
        for (final (i, t) in const ['First', 'Second', 'Third'].indexed)
          bookJson(t, series: 'Saga #${i + 1}', details: true),
      ],
    );
    phone = FakeTransfers(dir);
    final client = AbsClient(testAccount, httpClient: server.client);
    final store = JsonStore(Directory('${dir.path}/data'));
    settings = Settings(await SharedPreferences.getInstance());
    library = LibraryStore(client, store);
    downloads = Downloads(client, store, phone, dir);
    await downloads.load();
    player = PlayerController(
      engine: FakeEngine(),
      client: client,
      library: library,
      downloads: downloads,
      sync: ProgressSync(client, store),
      settings: settings,
      history: History(client, store),
    );
    auto = AutoDownloads(
      player: player,
      library: library,
      downloads: downloads,
      settings: settings,
      now: () => now,
    );
  });
  tearDown(() async {
    player.dispose();
    await downloads.close();
    await filesWritten();
    dir.deleteSync(recursive: true);
  });

  Future<void> at(List<Map<String, dynamic>> p) async {
    server.progress = p;
    await library.refresh();
    await auto.check();
  }

  test('fetches the next book near the end, over Wi-Fi', () async {
    await at([progress('first', 20000)]); // over four hours left
    expect(phone.queued, isEmpty);
    await at([progress('first', 30000, hoursAgo: 0)]);
    expect(phone.queued.keys.map((k) => k.$1).toSet(), {'second'});
    expect(phone.queued.values.every((f) => f.byItself), isTrue);
    expect(downloads.isByItself('second'), isTrue);
  });

  test('a book turned down is not fetched again', () async {
    await at([progress('first', 30000)]);
    await downloads.remove('second');
    await auto.check();
    expect(phone.queued, isEmpty);
    // Unless the person asks for it, and then over any connection.
    await downloads.download(library.byId('second')!);
    expect(phone.queued.values.every((f) => !f.byItself), isTrue);
  });

  test('can be turned off', () async {
    settings.setDownloadNext(false);
    await at([progress('first', 30000)]);
    expect(phone.queued, isEmpty);
  });

  Future<void> downloadFirst() async {
    await library.refresh();
    await downloads.download(library.byId('first')!);
    phone.finish('first', 1);
    phone.finish('first', 2);
    await pumpEventQueue();
    await downloads.idle;
    expect(downloads.isDownloaded('first'), isTrue);
  }

  test('removes a finished book after a day', () async {
    await downloadFirst();
    await at([progress('first', 0, finished: true, hoursAgo: -1)]);
    now = now.add(const Duration(hours: 20));
    await auto.check();
    expect(downloads.isDownloaded('first'), isTrue);
    now = now.add(const Duration(hours: 10));
    await auto.check();
    expect(downloads.isDownloaded('first'), isFalse);
    expect(server.log.where((l) => l.startsWith('DELETE')), isEmpty);
  });

  test('keeps a book downloaded again after finishing it', () async {
    await downloadFirst();
    await at([progress('first', 0, finished: true, hoursAgo: 72)]);
    expect(downloads.isDownloaded('first'), isTrue);
  });
}
