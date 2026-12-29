import 'dart:io';

import 'package:audiobooks_app/api/abs_client.dart';
import 'package:audiobooks_app/api/models.dart';
import 'package:audiobooks_app/data/downloads.dart';
import 'package:audiobooks_app/data/json_store.dart';
import 'package:audiobooks_app/data/progress_sync.dart';
import 'package:audiobooks_app/ui/format.dart';
import 'package:audiobooks_app/ui/library_page.dart';
import 'package:audiobooks_app/ui/search_page.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('abs'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('only falls back to plain http on a home network', () {
    expect(serverCandidates('books.example.com/'), [
      'https://books.example.com',
    ]);
    expect(serverCandidates('192.168.1.5:13378'), [
      'https://192.168.1.5:13378',
      'http://192.168.1.5:13378',
    ]);
    expect(serverCandidates('nas:13378').last, 'http://nas:13378');
    expect(serverCandidates('http://books.example.com/abs/'), [
      'http://books.example.com/abs',
    ]);
    expect(isPrivateHost('172.32.0.1'), isFalse);
    expect(isPrivateHost('8.8.8.8'), isFalse);
  });

  test('renews an expired token once for many requests', () async {
    final server = FakeServer()..access = 'something-newer';
    Account? saved;
    final client = AbsClient(
      testAccount,
      httpClient: server.client,
      onAccountChanged: (a) async => saved = a,
    );
    await Future.wait([client.libraries(), client.me(), client.libraries()]);
    expect(server.refreshes, 1);
    expect(saved?.refreshToken, 'refresh-new-1');
  });

  test('being offline does not sign out, a refused token does', () async {
    final server = FakeServer()..down = true;
    var signedOut = false;
    final client = AbsClient(
      testAccount,
      httpClient: server.client,
      onSignedOut: () => signedOut = true,
    );
    await expectLater(client.me(), throwsA(isA<OfflineException>()));
    expect(signedOut, isFalse);
    server
      ..down = false
      ..access = 'x'
      ..refresh = 'x';
    await expectLater(client.me(), throwsA(isA<ApiException>()));
    expect(signedOut, isTrue);
  });

  test('listening offline is kept and sent later, once', () async {
    final server = FakeServer()..down = true;
    final client = AbsClient(testAccount, httpClient: server.client);
    final store = JsonStore(dir);
    final book = Book.fromJson(bookJson('Dracula', details: true));
    final sync = ProgressSync(client, store)..begin(book, 100, local: true);
    sync.update(130, 30);
    await sync.flush();
    expect(sync.pendingCount, 1);

    // The app is closed and opened again with a connection.
    server.down = false;
    final later = ProgressSync(client, store);
    await later.load();
    await later.flush();
    expect(later.pendingCount, 0);
    final sent = server.sessions.values.single;
    expect(sent['currentTime'], 130);
    expect(sent['timeListening'], 30);
    final again = ProgressSync(client, store);
    await again.load();
    expect(again.pendingCount, 0);
  });

  test('rejected sessions are dropped, server trouble is retried', () async {
    final server = FakeServer()..sessionStatus = 503;
    final sync = ProgressSync(
      AbsClient(testAccount, httpClient: server.client),
      JsonStore(dir),
    )..begin(Book.fromJson(bookJson('Dracula')), 0, local: false);
    sync.update(5, 5);
    await sync.flush();
    expect(sync.pendingCount, 1);
    server.sessionStatus = 403;
    await sync.flush();
    expect(sync.pendingCount, 0);
  });

  test('downloads a book, survives a restart, and removes it', () async {
    final server = FakeServer();
    final client = AbsClient(testAccount, httpClient: server.client);
    final store = JsonStore(dir);
    final files = Directory('${dir.path}/books');
    final book = Book.fromJson(bookJson('Dracula', details: true));
    await Downloads(client, store, files).download(book);
    final d = Downloads(client, store, files);
    await d.load();
    expect(d.isDownloaded(book.id), isTrue);
    expect(d.trackFile(book.id, book.tracks.first).lengthSync(), 10);
    await d.remove(book.id);
    expect(d.isDownloaded(book.id), isFalse);
    expect(files.listSync(), isEmpty);
  });

  test('groups series in reading order and searches every field', () {
    final books = [
      Book.fromJson(bookJson('Second', series: 'Saga #2, Other')),
      Book.fromJson(bookJson('Tenth', series: 'Saga #10')),
      Book.fromJson(bookJson('First', series: 'Saga #1', author: 'A B, C D')),
    ];
    final g = groupBySeries(books);
    expect(g['Saga']!.map((b) => b.title), ['First', 'Second', 'Tenth']);
    expect(g['Other'], hasLength(1));
    expect(groupByAuthor(books)['C D'], hasLength(1));
    expect(searchBooks(books, 'saga b').single.title, 'First');
    expect(searchBooks(books, ' '), isEmpty);
  });

  test('a book without chapters gets one per file', () {
    final json = bookJson('Plain', details: true, chapters: ['x']);
    (json['media'] as Map)['chapters'] = <Object>[];
    final b = Book.fromJson(json);
    expect(b.chapters.map((c) => c.title), ['Part 1', 'Part 2']);
    expect(b.chapterIndexAt(b.chapters[1].start), 1);
  });

  test('formats times', () {
    expect(formatLength(54720), '15h 12m');
    expect(formatLength(3599), '1h 00m');
    expect(formatClock(3729), '1:02:09');
    expect(formatClock(866), '14:26');
    expect(formatSpeed(1.5), '1.5x');
    expect(formatSpeed(1), '1x');
    expect(formatSpeed(1.25), '1.25x');
  });
}
