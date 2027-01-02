import 'dart:io';

import 'package:audiobooks_app/api/abs_client.dart';
import 'package:audiobooks_app/app.dart';
import 'package:audiobooks_app/data/json_store.dart';
import 'package:audiobooks_app/data/settings.dart';
import 'package:audiobooks_app/ui/root.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

/// Set SCREENSHOTS=1 with --update-goldens to save a picture of each screen
/// in build/screens.
final _pictures = Platform.environment['SCREENSHOTS'] != null;

void main() {
  late Directory dir;
  late FakeServer server;
  late FakeEngine engine;

  setUpAll(() async {
    // Real letters: the stand-in font is far wider than any real one.
    final text = FontLoader('Albert Sans');
    for (final w in [400, 500, 600, 700]) {
      text.addFont(rootBundle.load('assets/fonts/AlbertSans-$w.ttf'));
    }
    await text.load();
    final icons = Directory(Platform.environment['FLUTTER_ROOT'] ?? '').path;
    final f = File(
      '$icons/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (f.existsSync()) {
      final bytes = ByteData.sublistView(f.readAsBytesSync());
      await (FontLoader('MaterialIcons')..addFont(Future.value(bytes))).load();
    }
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('abs');
    engine = FakeEngine();
    final now = DateTime.now().millisecondsSinceEpoch;
    Map<String, dynamic> at(String id, double hours, double total, int order) =>
        {
          'libraryItemId': id,
          'currentTime': hours * 3600,
          'duration': total * 3600,
          'isFinished': false,
          'lastUpdate': now - order * 100000,
        };
    server = FakeServer(
      books: [
        bookJson(
          'Moby-Dick',
          author: 'Herman Melville',
          hours: 24.5,
          details: true,
          description: 'Ishmael joins the whaler Pequod and finds its captain, Ahab, sailing not for oil but for revenge on the white whale that took his leg.',
          chapters: const [
            'Loomings',
            'The Carpet-Bag',
            'The Spouter-Inn',
            'The Counterpane',
            'Breakfast',
            'The Street',
            'The Chapel',
            'The Pulpit',
          ],
        ),
        bookJson('Dracula', author: 'Bram Stoker', hours: 15, details: true),
        bookJson('The Time Machine', author: 'H. G. Wells', hours: 3.5),
        bookJson('Frankenstein', author: 'Mary Shelley', added: 9),
        bookJson('Pride and Prejudice', author: 'Jane Austen', added: 8),
        bookJson('Middlemarch', author: 'George Eliot', added: 7),
        bookJson('Treasure Island', author: 'R. L. Stevenson', added: 6),
        bookJson(
          'The Hound of the Baskervilles',
          author: 'A. Conan Doyle',
          series: 'Sherlock Holmes #5',
          added: 5,
        ),
        bookJson('Jane Eyre', author: 'Charlotte Brontë', added: 4),
      ],
      progress: [
        at('moby-dick', 9.3, 24.5, 0),
        at('dracula', 11.3, 15, 1),
        at('the-time-machine', 1.4, 3.5, 2),
      ],
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<AppModel> start(
    WidgetTester t, {
    Account? account = testAccount,
    Size size = const Size(390, 844),
    double textScale = 1,
  }) async {
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = size * 2;
    t.view.padding = const FakeViewPadding(top: 94, bottom: 40);
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final prefs = await SharedPreferences.getInstance();
    final model = AppModel(
      engine: engine,
      settings: Settings(prefs),
      vault: MemoryVault(account),
      dir: dir,
      transfers: FakeTransfers(dir),
      httpClient: server.client,
    );
    await t.runAsync(() async {
      await model.start();
      await waitUntil(() => model.session?.library.loading != true);
      await filesWritten();
    });
    await t.pumpWidget(AudiobooksApp(model: model));
    await t.pump();
    addTearDown(() => model.session?.player.dispose());
    return model;
  }

  /// Lets real file and network work finish, then animations.
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6 || (JsonStore.pending > 0 && i < 200); i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> picture(WidgetTester t, String name) async {
    if (!_pictures) return;
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('../build/screens/$name.png'),
    );
  }

  /// Leaves no timer running when a test ends.
  Future<void> finish(WidgetTester t, AppModel model) async {
    await t.pumpWidget(const SizedBox());
    model.session?.player.dispose();
    model.session = null;
    await settle(t);
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('resuming, the player and its sheets', (t) async {
    final model = await start(t);
    await settle(t);
    await picture(t, '1-listening');
    await t.tap(find.textContaining('Resume, '));
    await settle(t);
    expect(engine.playing, isTrue);
    expect(engine.position, 9.3 * 3600);
    await t.tap(find.text('Now playing'));
    await settle(t);
    expect(find.byTooltip('Pause'), findsOneWidget);
    await picture(t, '2-player');

    await t.tap(find.byTooltip('Forward 30 seconds'));
    await settle(t);
    expect(engine.position, 9.3 * 3600 + 30);
    await t.tap(find.text('Sleep'));
    await settle(t);
    await picture(t, '3-sleep');
    await t.tap(find.text('At the end of this chapter'));
    await settle(t);
    expect(model.session!.player.sleep, isNotNull);
    await t.tap(find.text('Chapters'));
    await settle(t);
    await picture(t, '4-chapters');
    await t.tap(find.text('Loomings'));
    await settle(t);
    expect(engine.position, 0);
    // Gone to the first chapter, so there is a way back.
    await picture(t, 'way-back');
    await t.tap(find.textContaining('Go back to').last);
    await settle(t);
    expect(engine.position, closeTo(9.3 * 3600, 1));
    // A tap on the bar does nothing; dragging its knob does.
    final bar = t.getRect(find.byType(Slider));
    await t.tapAt(Offset(bar.left + 20, bar.center.dy));
    await settle(t);
    expect(engine.position, closeTo(9.3 * 3600, 1));
    final knob = Offset(
      bar.left + bar.width * (9.3 * 3600 - 3 * 24.5 * 450) / (24.5 * 450),
      bar.center.dy,
    );
    // Caught a little beside its middle. A busy phone reports a quick drag in
    // a few big steps.
    final finger = await t.startGesture(knob + const Offset(10, 0));
    await finger.moveBy(const Offset(100, 0));
    await finger.moveBy(const Offset(50, 0));
    await finger.up();
    await settle(t);
    expect(engine.position, greaterThan(9.3 * 3600 + 1000));
    await t.tap(find.textContaining('Go back to').last);
    await settle(t);
    await t.tap(find.text('Speed'));
    await settle(t);
    await t.tap(find.text('1.5x'));
    await settle(t);
    expect(engine.speed, 1.5);
    await picture(t, '5-speed');
    await finish(t, model);
  });

  testWidgets('library, book, search and settings', (t) async {
    final model = await start(t);
    await settle(t);
    await t.tap(find.text('Library'));
    await settle(t);
    await t.tap(find.text('Moby-Dick').last);
    await settle(t);
    expect(find.text('38% done'), findsNothing);
    expect(find.textContaining('38% done'), findsOneWidget);
    await t.tap(find.text('Resume'));
    await settle(t);
    await picture(t, '6-book');
    await t.tap(find.byType(BackButton));
    await settle(t);
    await picture(t, '7-library');
    await t.tap(find.text('Series'));
    await settle(t);
    expect(find.text('Sherlock Holmes'), findsOneWidget);
    await t.tap(find.text('Search'));
    await settle(t);
    await t.enterText(find.byType(TextField), 'jane');
    await settle(t);
    expect(find.text('Jane Eyre'), findsWidgets);
    await picture(t, '8-search');
    await t.tap(find.byTooltip('Stats and settings').last);
    await settle(t);
    expect(find.text('25h 00m'), findsOneWidget);
    await picture(t, '9-settings');
    await t.scrollUntilVisible(
      find.text('Privacy policy'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await finish(t, model);
  });

  testWidgets('small phone with large text does not overflow', (t) async {
    final model = await start(t, size: const Size(320, 568), textScale: 1.6);
    await settle(t);
    await t.ensureVisible(find.textContaining('Resume, '));
    await t.tap(find.textContaining('Resume, '));
    await settle(t);
    await t.tap(find.text('Library'));
    await settle(t);
    await t.tap(find.textContaining('left in chapter'));
    await settle(t);
    expect(find.byTooltip('Close player'), findsOneWidget);
    await picture(t, 'small-player');
    await finish(t, model);
  });

  testWidgets('a series, its author and the next book', (t) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    server.books.addAll([
      for (final (i, title) in const [
        'A Study in Scarlet',
        'The Sign of the Four',
        'The Adventures',
      ].indexed)
        bookJson(
          title,
          author: 'A. Conan Doyle',
          series: 'Sherlock Holmes #${i + 1}',
          hours: 5,
          details: true,
        ),
    ]);
    server.progress.add({
      'libraryItemId': 'a-study-in-scarlet',
      'currentTime': 0,
      'duration': 18000,
      'isFinished': true,
      'lastUpdate': now,
    });
    final model = await start(t);
    await settle(t);
    await t.scrollUntilVisible(
      find.text('Next in your series'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('The Sign of the Four'), findsWidgets);
    await t.tap(find.text('Library'));
    await settle(t);
    await t.tap(find.text('Series'));
    await settle(t);
    await t.tap(find.text('Sherlock Holmes'));
    await settle(t);
    expect(find.text('4 books, 25h 00m, 1 finished'), findsOneWidget);
    expect(find.text('Book 1, Finished'), findsOneWidget);
    expect(find.text('Book 5, 10h 00m'), findsOneWidget);
    await picture(t, 'series');
    await t.tap(find.text('A Study in Scarlet').last);
    await settle(t);
    expect(find.text('Next: The Sign of the Four'), findsOneWidget);
    await picture(t, 'finished-book');
    await t.tap(find.text('A. Conan Doyle').last);
    await settle(t);
    expect(find.text('Sherlock Holmes'), findsOneWidget);
    await picture(t, 'author');
    await t.tap(find.byType(BackButton));
    await settle(t);
    await t.tap(find.byType(BackButton));
    await settle(t);
    await t.tap(find.text('Start The Sign of the Four'));
    await settle(t);
    expect(model.session!.player.book!.title, 'The Sign of the Four');
    engine.moveTo(18000);
    engine.complete();
    await settle(t);
    await t.tap(find.textContaining('left in chapter'));
    await settle(t);
    expect(find.text('Next: The Adventures'), findsOneWidget);
    await picture(t, 'book-finished');
    await t.tap(find.text('Next: The Adventures'));
    await settle(t);
    expect(model.session!.player.book!.title, 'The Adventures');
    await finish(t, model);
  });

  testWidgets('landscape player', (t) async {
    final model = await start(t, size: const Size(844, 390));
    await settle(t);
    await model.session!.player.open(model.session!.library.books.first);
    await settle(t);
    await t.tap(find.textContaining('left in chapter'));
    await settle(t);
    await picture(t, 'landscape-player');
    await finish(t, model);
  });

  testWidgets('works offline with what was loaded before', (t) async {
    await finish(t, await start(t));
    server.down = true;
    final model = await start(t);
    await settle(t);
    expect(find.text('Moby-Dick'), findsWidgets);
    expect(find.textContaining('Offline'), findsOneWidget);
    await picture(t, 'offline');
    await finish(t, model);
  });

  testWidgets('signed out', (t) async {
    await start(t, account: null);
    await t.tap(find.text('Sign in'));
    await t.pump();
    expect(find.textContaining('Fill in'), findsOneWidget);
    expect(find.text('Privacy policy'), findsOneWidget);
    await picture(t, 'login');
  });

  testWidgets('notes on bookmarks, history and sound', (t) async {
    final model = await start(t);
    await settle(t);
    await t.tap(find.textContaining('Resume, '));
    await settle(t);
    final player = model.session!.player;
    final began = DateTime.now();
    for (var i = 0; i < 90; i++) {
      engine.moveTo(engine.position + 1);
      player.history.reach(engine.position);
    }
    player.history.here; // Too short by the clock to be shown.
    server.sessions['tablet'] = {
      'libraryItemId': 'moby-dick',
      'deviceInfo': {'deviceId': 'tablet'},
      'startTime': 20000,
      'currentTime': 33480,
      'timeListening': 13480,
      'startedAt': began
          .subtract(const Duration(hours: 30))
          .millisecondsSinceEpoch,
      'updatedAt': began
          .subtract(const Duration(hours: 26))
          .millisecondsSinceEpoch,
    };
    await t.tap(find.text('Now playing'));
    await settle(t);
    await t.tap(find.text('Bookmarks'));
    await settle(t);
    await t.tap(find.textContaining('Add at'));
    await settle(t);
    await t.tap(find.byTooltip('Write a note'));
    await settle(t);
    await t.enterText(find.byType(TextField), 'The whale is first seen');
    await settle(t);
    await picture(t, 'note');
    await t.tap(find.text('Save'));
    await settle(t);
    expect(find.text('The whale is first seen'), findsOneWidget);
    expect(server.bookmarks.single['title'], 'The whale is first seen');
    await picture(t, 'bookmarks');
    await t.tapAt(const Offset(200, 60));
    await settle(t);
    await t.tap(find.text('History'));
    await settle(t);
    expect(find.textContaining('on another device'), findsOneWidget);
    await picture(t, 'history');
    await t.tap(find.textContaining('on another device'));
    await settle(t);
    expect(engine.position, 33480);
    await t.tap(find.text('Speed'));
    await settle(t);
    await t.tap(find.text('Louder'));
    await settle(t);
    expect(engine.boost, 4);
    await picture(t, 'sound');
    await finish(t, model);
  });

  testWidgets('listening statistics', (t) async {
    final now = DateTime.now();
    for (var i = 0; i < 300; i++) {
      final d = DateTime(now.year, now.month, now.day - i);
      if (i % 9 == 4) continue;
      server.days['${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}'] =
          1200 + (i * 7919) % 7000;
    }
    server.listenedTo = {
      for (final (i, title) in const ['Moby-Dick', 'Dracula'].indexed)
        title: {
          'id': title.toLowerCase(),
          'timeListening': 50000 - i * 20000,
          'mediaMetadata': {'title': title},
        },
    };
    final model = await start(t);
    await settle(t);
    await t.tap(find.byTooltip('Stats and settings'));
    await settle(t);
    await t.tap(find.text('More about your listening'));
    await settle(t);
    expect(find.textContaining('Today: '), findsOneWidget);
    expect(find.text('4'), findsOneWidget); // days in a row
    await picture(t, 'stats-week');
    await t.tap(find.text('12 months'));
    await settle(t);
    await picture(t, 'stats-year');
    await finish(t, model);
  });
}
