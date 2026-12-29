import 'dart:io';

import 'package:audiobooks_app/app.dart';
import 'package:audiobooks_app/data/settings.dart';
import 'package:audiobooks_app/phone/home_widget.dart';
import 'package:audiobooks_app/phone/phone_bridge.dart';
import 'package:audiobooks_app/phone/pocket_guard.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

class _Board implements WidgetBoard {
  Map<String, Object?> values = {};
  int shows = 0;
  @override
  Future<void> start() async {}
  @override
  Future<void> show(Map<String, Object?> v) async {
    values = v;
    shows++;
  }

  @override
  Future<void> showCover(List<int>? bytes) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppModel model;
  late FakeEngine engine;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('abs');
    engine = FakeEngine();
    model = AppModel(
      engine: engine,
      settings: Settings(await SharedPreferences.getInstance()),
      vault: MemoryVault(testAccount),
      dir: dir,
      transfers: FakeTransfers(dir),
      httpClient: FakeServer(
        books: [
          bookJson('Dracula', hours: 1, series: 'Gothic #1', details: true),
          bookJson('Emma', hours: 2, details: true),
        ],
        progress: [
          {
            'libraryItemId': 'dracula',
            'currentTime': 1800,
            'duration': 3600,
            'isFinished': false,
            'lastUpdate': DateTime.now().millisecondsSinceEpoch,
          },
        ],
      ).client,
    );
    await model.start();
    await waitUntil(() => model.session!.library.loadedOnce);
    await filesWritten();
  });
  tearDown(() async {
    model.session?.player.dispose();
    model.session = null;
    await filesWritten();
    dir.deleteSync(recursive: true);
  });

  test('the widget follows the current book', () async {
    final board = _Board();
    HomeWidgetUpdater(model, board).start();
    await pumpEventQueue();
    expect(board.values, {
      'title': 'Dracula',
      'author': 'Someone',
      'left': '30 min left',
      'percent': 50,
      'playing': false,
    });
    await engine.remote.play!();
    await pumpEventQueue();
    expect(board.values['playing'], isTrue);
    final shows = board.shows;
    engine.moveTo(1801);
    model.session!.library.notifyListeners();
    await pumpEventQueue();
    expect(board.shows, shows);
    await model.session!.player.open(model.session!.library.byId('emma')!);
    await pumpEventQueue();
    expect(board.values['title'], 'Emma');
    await model.signOut();
    await pumpEventQueue();
    expect(board.values['title'], isNull);
  });

  test('the pocket guard is on only while a book is open', () async {
    const channel = MethodChannel('com.danopat.audiobooks_app/pocket');
    final sent = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (c) async {
          sent.add(c.arguments);
          return null;
        });
    final guard = PocketGuard(model)..start();
    await engine.remote.play!();
    guard.didChangeAppLifecycleState(AppLifecycleState.paused);
    guard.didChangeAppLifecycleState(AppLifecycleState.resumed);
    model.settings.setPocketGuard(false);
    await pumpEventQueue();
    expect(sent, [false, true, false, true, false]);
  });

  test('the car gets its lists and can play', () async {
    final car = PhoneBridge(model);
    final lists =
        (await car.handle(const MethodCall('library')))!
            as Map<String, Object?>;
    List<Object?> titles(String k) => [
      for (final b in lists[k]! as List) (b as Map)['title'],
    ];
    expect(titles('listening'), ['Dracula']);
    expect(titles('books'), ['Dracula', 'Emma']);
    expect(titles('series'), ['Gothic']);
    expect(await car.handle(const MethodCall('play', {'id': 'emma'})), isTrue);
    expect(model.session!.player.book!.id, 'emma');
    expect(engine.playing, isTrue);
    final chapters = await car.handle(const MethodCall('chapters'));
    expect((chapters! as List).length, 3);
    await car.handle(const MethodCall('chapter', {'index': 1}));
    expect(engine.position, 2400);
    await car.handle(const MethodCall('speed'));
    expect(engine.speed, 1.25);
    await car.handle(const MethodCall('toggle'));
    expect(engine.playing, isFalse);
    expect(await car.handle(const MethodCall('play', {'id': 'x'})), isFalse);
  });
}
