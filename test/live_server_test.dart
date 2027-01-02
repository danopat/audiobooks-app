// Checks the API client against a real Audiobookshelf server:
//   ABS_URL=http://localhost:13378 ABS_USER=root ABS_PASSWORD=... \
//     flutter test test/live_server_test.dart
// Uses the first library and changes progress and bookmarks on one book, so
// point it at a test server.
import 'dart:async';
import 'dart:io';

import 'package:audiobooks_app/api/abs_client.dart';
import 'package:audiobooks_app/data/downloads.dart';
import 'package:audiobooks_app/data/json_store.dart';
import 'package:audiobooks_app/data/progress_sync.dart';
import 'package:audiobooks_app/data/stats.dart';
import 'package:audiobooks_app/data/transfers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

/// Fetches with a plain request. The phone's own download service, which the
/// app uses, only exists on a phone.
class _HttpTransfers implements Transfers {
  _HttpTransfers(this.root);
  final Directory root;
  final _events = StreamController<TransferEvent>.broadcast();

  @override
  Stream<TransferEvent> get events => _events.stream;
  @override
  Future<void> start() async {}
  @override
  Future<Set<(String, int)>> active() async => {};
  @override
  Future<void> cancel(String bookId) async {}
  @override
  Future<void> cancelAll() async {}

  @override
  Future<bool> add(List<TransferRequest> files) async {
    for (final f in files) {
      final r = await http.get(
        Uri.parse(f.url),
        headers: {'authorization': 'Bearer ${f.token}'},
      );
      final ok = r.statusCode == 200;
      if (ok) {
        File('${root.path}/${f.folder}/${f.filename}')
          ..createSync(recursive: true)
          ..writeAsBytesSync(r.bodyBytes);
      }
      _events.add(
        TransferEvent(
          f.bookId,
          f.track,
          ok ? TransferState.complete : TransferState.failed,
          status: r.statusCode,
        ),
      );
    }
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // Tests can't use the network otherwise.
  final url = Platform.environment['ABS_URL'];
  test('signs in, streams, syncs, bookmarks and downloads', () async {
    final server = await AbsClient.findServer(url!);
    final user = Platform.environment['ABS_USER'] ?? 'root';
    await expectLater(
      AbsClient.login(server, user, 'wrong'),
      throwsA(isA<ApiException>()),
    );
    final account = await AbsClient.login(
      server,
      user,
      Platform.environment['ABS_PASSWORD'] ?? '',
    );
    expect(account.refreshToken, isNotNull);

    // Start with a dead access token, as after an hour away.
    final client = AbsClient(
      Account.fromJson({...account.toJson(), 'accessToken': 'expired'}),
    );
    final libraries = await client.libraries();
    expect(client.account.accessToken, isNot('expired'));
    final books = await client.books(libraries.first.id);
    final short = books.firstWhere((b) => b.numTracks > 1);
    final book = await client.book(short.id);
    expect(book.tracks.length, short.numTracks);
    expect(book.chapters, isNotEmpty);

    final urls = await client.openStream(book.id, {
      'deviceId': 'live-test',
      'clientName': 'Live test',
    });
    final audio = await http.get(
      urls[book.tracks[1].index]!,
      headers: {'range': 'bytes=0-99'},
    );
    expect(audio.statusCode, 206);
    expect(audio.bodyBytes, hasLength(100));

    final dir = Directory.systemTemp.createTempSync('abs');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = JsonStore(dir);
    final sync = ProgressSync(
      client,
      store,
      device: {'deviceId': 'live-${DateTime.now().millisecondsSinceEpoch}'},
    )..begin(book, 0, local: false);
    sync.update(42, 42);
    await sync.flush();
    expect(sync.pendingCount, 0);
    expect((await client.progress(book.id))!.currentTime, 42);
    sync.update(50, 8);
    await sync.flush();
    expect((await client.progress(book.id))!.currentTime, 50);
    final stats = ListeningStats.fromJson(await client.stats());
    expect(stats.total, greaterThanOrEqualTo(50));
    expect(stats.onDay(DateTime.now()), greaterThanOrEqualTo(50));
    final past = (await client.sessions(book.id)).first;
    expect(past.deviceId, sync.device!['deviceId']);
    expect((past.from, past.to, past.listened), (0, 50, 50));

    await client.setFinished(book.id, true);
    expect((await client.progress(book.id))!.isFinished, isTrue);
    await client.setFinished(book.id, false);
    expect((await client.progress(book.id))!.currentTime, 0);

    await client.addBookmark(book.id, 33, 'Here');
    var marks = (await client.me()).$2.where((b) => b.itemId == book.id);
    expect(marks.map((b) => b.time), contains(33));
    await client.renameBookmark(book.id, 33, 'Why: a note, with “quotes”');
    marks = (await client.me()).$2.where((b) => b.itemId == book.id);
    expect(
      marks.firstWhere((b) => b.time == 33).title,
      'Why: a note, with “quotes”',
    );
    await client.removeBookmark(book.id, 33);
    marks = (await client.me()).$2.where((b) => b.itemId == book.id);
    expect(marks.map((b) => b.time), isNot(contains(33)));

    final downloads = Downloads(client, store, _HttpTransfers(dir), dir);
    await downloads.load();
    await downloads.resume();
    await downloads.download(book);
    for (var i = 0; i < 100 && !downloads.isDownloaded(book.id); i++) {
      expect(downloads.errorOf(book.id), isNull);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(downloads.isDownloaded(book.id), isTrue);
    final whole = (await http.get(urls[1]!)).bodyBytes;
    final first = downloads.trackFile(book.id, book.tracks.first);
    expect(first.readAsBytesSync(), whole);
    await downloads.remove(book.id);
    expect(first.existsSync(), isFalse);
    await downloads.close();

    await client.logout();
  }, skip: url == null ? 'Set ABS_URL to run against a server' : false);
}
