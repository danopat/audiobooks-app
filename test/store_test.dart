import 'dart:io';

import 'package:audiobooks_app/app.dart';
import 'package:audiobooks_app/data/json_store.dart';
import 'package:audiobooks_app/data/settings.dart';
import 'package:audiobooks_app/ui/root.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fakes.dart';

/// Pictures of the app for the App Store, in the sizes Apple asks for:
///
///     SCREENSHOTS=1 FLUTTER_ROOT=<path to flutter> \
///       flutter test --update-goldens test/store_test.dart
///
/// They are saved in build/store. The books are all in the public domain.
void main() {
  final skip = Platform.environment['SCREENSHOTS'] == null;
  // Name, size in points, and the space Apple keeps for the camera and the
  // home bar.
  const phones = [
    ('6.9', Size(440, 956), 62.0, 34.0),
    ('6.3', Size(402, 874), 62.0, 34.0),
  ];

  setUpAll(() async {
    if (skip) return;
    final text = FontLoader('Albert Sans');
    for (final w in [400, 500, 600, 700]) {
      text.addFont(rootBundle.load('assets/fonts/AlbertSans-$w.ttf'));
    }
    await text.load();
    final icons = File(
      '${Platform.environment['FLUTTER_ROOT']}'
      '/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ).readAsBytesSync();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(Future.value(ByteData.sublistView(icons)))).load();
  });

  for (final (name, size, top, bottom) in phones) {
    testWidgets('App Store pictures, $name inch', skip: skip, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final dir = Directory.systemTemp.createTempSync('abs');
      SharedPreferences.setMockInitialValues({});
      final now = DateTime.now().millisecondsSinceEpoch;
      Map<String, dynamic> at(
        String id,
        double hours,
        double total,
        int order, {
        bool finished = false,
      }) => {
        'libraryItemId': id,
        'currentTime': hours * 3600,
        'duration': total * 3600,
        'isFinished': finished,
        'lastUpdate': now - order * 100000,
      };
      final server = FakeServer(
        books: [
          bookJson(
            'Moby-Dick',
            author: 'Herman Melville',
            hours: 24.5,
            details: true,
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
          bookJson('Jane Eyre', author: 'Charlotte Brontë', added: 5),
          for (final (i, (title, hours)) in const [
            ('A Study in Scarlet', 4.7),
            ('The Sign of the Four', 4.6),
            ('The Adventures of Sherlock Holmes', 10.8),
            ('The Memoirs of Sherlock Holmes', 8.9),
            ('The Hound of the Baskervilles', 6.4),
          ].indexed)
            bookJson(
              title,
              author: 'A. Conan Doyle',
              series: 'Sherlock Holmes #${i + 1}',
              hours: hours,
              details: true,
            ),
        ],
        progress: [
          at('moby-dick', 9.3, 24.5, 0),
          at('dracula', 11.3, 15, 1),
          at('the-time-machine', 1.4, 3.5, 2),
          at('a-study-in-scarlet', 0, 4.7, 3, finished: true),
        ],
      );
      final today = DateTime.now();
      for (var i = 0; i < 30; i++) {
        if (i % 9 == 4) continue;
        final d = DateTime(today.year, today.month, today.day - i);
        server.days['${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}'] =
            1200 + (i * 7919) % 7000;
      }
      server.listenedTo = {
        for (final (i, title) in const [
          'Moby-Dick',
          'Dracula',
          'The Time Machine',
        ].indexed)
          title: {
            'id': title.toLowerCase(),
            'timeListening': 33480 - i * 11000,
            'mediaMetadata': {'title': title},
          },
      };
      for (final (i, (from, to)) in const [
        (30600, 33480),
        (26100, 30600),
        (22800, 26100),
        (18000, 22800),
        (14700, 18000),
      ].indexed) {
        final end = today.subtract(Duration(hours: 9 + i * 23));
        server.sessions['$i'] = {
          'libraryItemId': 'moby-dick',
          'deviceInfo': {'deviceId': 'tablet'},
          'startTime': from,
          'currentTime': to,
          'timeListening': to - from,
          'startedAt': end
              .subtract(Duration(seconds: to - from))
              .millisecondsSinceEpoch,
          'updatedAt': end.millisecondsSinceEpoch,
        };
      }
      t.view.devicePixelRatio = 3;
      t.view.physicalSize = size * 3;
      t.view.padding = FakeViewPadding(top: top * 3, bottom: bottom * 3);
      addTearDown(t.view.reset);
      final model = AppModel(
        engine: FakeEngine(),
        settings: Settings(await SharedPreferences.getInstance()),
        vault: MemoryVault(testAccount),
        dir: dir,
        transfers: FakeTransfers(dir),
        httpClient: server.client,
      );
      Future<void> settle() async {
        for (var i = 0; i < 8 || (JsonStore.pending > 0 && i < 200); i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      Future<void> picture(String screen) => expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../build/store/$name/$screen.png'),
      );

      await t.runAsync(() async {
        await model.start();
        await waitUntil(() => model.session?.library.loading != true);
      });
      await t.pumpWidget(AudiobooksApp(model: model));
      await settle();
      await picture('listening');
      await t.tap(find.byTooltip('Stats and settings'));
      await settle();
      await t.tap(find.text('More about your listening'));
      await settle();
      await picture('stats');
      for (var i = 0; i < 2; i++) {
        await t.tap(find.byType(BackButton).last);
        await settle();
      }
      await t.tap(find.text('Library'));
      await settle();
      await picture('library');
      await t.tap(find.text('Series'));
      await settle();
      await t.tap(find.text('Sherlock Holmes'));
      await settle();
      await picture('series');
      await t.tap(find.text('Listening'));
      await settle();
      await t.tap(find.textContaining('Resume, '));
      await settle();
      await t.tap(find.text('Now playing'));
      await settle();
      await picture('player');
      await t.tap(find.text('Sleep'));
      await settle();
      await picture('sleep');
      await t.tapAt(const Offset(100, 100));
      await settle();
      await t.tap(find.text('History'));
      await settle();
      await picture('history');
      await t.tapAt(const Offset(100, 100));
      await settle();
      await t.tap(find.text('Chapters'));
      await settle();
      await t.tap(find.text('The Pulpit'));
      await settle();
      await picture('way-back');

      await t.pumpWidget(const SizedBox());
      model.session?.player.dispose();
      model.session = null;
      await settle();
      await t.pump(const Duration(seconds: 1));
      await t.runAsync(filesWritten);
      dir.deleteSync(recursive: true);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
