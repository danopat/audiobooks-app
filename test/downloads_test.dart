import 'dart:io';

import 'package:audiobooks_app/api/abs_client.dart';
import 'package:audiobooks_app/api/models.dart';
import 'package:audiobooks_app/data/downloads.dart';
import 'package:audiobooks_app/data/json_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fakes.dart';

void main() {
  late Directory dir;
  late FakeServer server;
  late FakeTransfers phone;
  final open = <Downloads>[];
  final book = Book.fromJson(bookJson('Dracula', details: true));
  const id = 'dracula';

  setUp(() {
    dir = Directory.systemTemp.createTempSync('abs');
    server = FakeServer();
    phone = FakeTransfers(dir);
  });
  tearDown(() async {
    for (final d in open) {
      await d.close();
    }
    open.clear();
    await filesWritten();
    dir.deleteSync(recursive: true);
  });

  /// Opens the app's downloads, as after a restart when called again.
  Future<Downloads> start() async {
    for (final d in open) {
      await d.close();
    }
    final d = Downloads(
      AbsClient(testAccount, httpClient: server.client),
      JsonStore(Directory('${dir.path}/data')),
      phone,
      dir,
    );
    open.add(d);
    await d.load();
    await d.resume();
    return d;
  }

  Future<void> settle() async {
    await pumpEventQueue();
    await open.last.idle;
  }

  test('shows progress over all files and finishes', () async {
    final d = await start();
    await d.download(book);
    expect(phone.queued, hasLength(2));
    phone.finish(id, 1);
    phone.progress(id, 2, .5);
    await settle();
    expect(d.progressOf(id), .75);
    phone.finish(id, 2);
    await settle();
    expect(d.isDownloaded(id), isTrue);
    expect(d.progressOf(id), isNull);
    await d.remove(id);
    expect(Directory('${dir.path}/books/$id').existsSync(), isFalse);
  });

  test('finds a book that finished while the app was closed', () async {
    await (await start()).download(book);
    await open.last.close();
    phone.finish(id, 1);
    phone.finish(id, 2);
    final d = await start();
    expect(d.isDownloaded(id), isTrue);
    expect(phone.added, 2);
  });

  test('asks again only for files the phone lost', () async {
    await (await start()).download(book);
    await open.last.close();
    phone.finish(id, 1);
    phone.queued.clear();
    final d = await start();
    expect(phone.queued.keys, [(id, 2)]);
    expect(d.progressOf(id), .5);
  });

  test('does not ask twice for files on their way', () async {
    await (await start()).download(book);
    await start();
    expect(phone.added, 2);
  });

  test('renews the sign-in when files waited too long', () async {
    final d = await start();
    await d.download(book);
    // Both refused at once, and one still listed as active by the phone.
    phone.fail(id, 1, 401, stillListed: true);
    phone.fail(id, 2, 401);
    await settle();
    expect(phone.queued, hasLength(2));
    expect(phone.added, 4);
    expect(d.errorOf(id), isNull);
    phone.fail(id, 1, 401);
    await settle();
    expect(server.refreshes, 1);
    expect(phone.queued[(id, 1)]!.token, 'access-new-1');
    phone.fail(id, 1, 401);
    await settle();
    expect(d.errorOf(id), isNotNull);
  });

  test('explains a refusal and forgets the book', () async {
    final d = await start();
    await d.download(book);
    phone.fail(id, 1, 403);
    await settle();
    expect(d.errorOf(id), contains("isn't allowed"));
    expect(phone.queued, isEmpty);
  });

  test('a failed download can be tried again', () async {
    final d = await start();
    await d.download(book);
    phone.finish(id, 1, content: 'short');
    await settle();
    expect(d.errorOf(id), contains('incomplete'));
    expect(d.trackFile(id, book.tracks.first).existsSync(), isFalse);
    await d.download(book);
    expect(d.errorOf(id), isNull);
    expect(phone.queued, hasLength(2));
  });

  test('cancelling leaves nothing, even if a file lands late', () async {
    final d = await start();
    await d.download(book);
    final late = Map.of(phone.queued);
    await d.remove(id);
    expect(phone.queued, isEmpty);
    phone.queued.addAll(late);
    phone.finish(id, 1);
    await settle();
    expect(Directory('${dir.path}/books/$id').existsSync(), isFalse);
    expect(d.progressOf(id), isNull);
  });
}
