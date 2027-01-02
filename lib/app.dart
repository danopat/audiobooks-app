import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'api/abs_client.dart';
import 'data/auto_downloads.dart';
import 'data/downloads.dart';
import 'data/history.dart';
import 'data/json_store.dart';
import 'data/library_store.dart';
import 'data/progress_sync.dart';
import 'data/settings.dart';
import 'data/transfers.dart';
import 'player/audio_engine.dart';
import 'player/player_controller.dart';

/// Where the sign-in is kept. The phone's own keychain in the real app.
abstract class AccountVault {
  Future<Account?> read();
  Future<void> write(Account? account);
}

class SecureVault implements AccountVault {
  static const _storage = FlutterSecureStorage(
    // Readable while locked, so listening can go on with the screen off.
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  @override
  Future<Account?> read() async {
    try {
      final s = await _storage.read(key: 'account');
      return s == null
          ? null
          : Account.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return null; // Unreadable after a restore to a new phone: sign in again.
    }
  }

  @override
  Future<void> write(Account? a) => a == null
      ? _storage.delete(key: 'account')
      : _storage.write(key: 'account', value: jsonEncode(a.toJson()));
}

/// Everything that belongs to one signed-in account.
class UserSession {
  UserSession({
    required this.client,
    required this.library,
    required this.downloads,
    required this.sync,
    required this.player,
    required this.keeper,
  });
  final AbsClient client;
  final LibraryStore library;
  final Downloads downloads;
  final ProgressSync sync;
  final PlayerController player;
  final AutoDownloads keeper;
}

class AppModel extends ChangeNotifier {
  AppModel({
    required this.engine,
    required this.settings,
    required this.vault,
    required this.dir,
    required this.transfers,
    this.shakes,
    this.httpClient,
  });
  final Stream<void> Function()? shakes;
  final http.Client? httpClient;
  final Transfers transfers;
  final AudioEngine engine;
  final Settings settings;
  final AccountVault vault;
  final Directory dir;

  UserSession? session;

  /// Set when the server ended the sign-in. Downloads stay playable.
  bool needsSignIn = false;

  Future<void> start() async {
    final account = await vault.read();
    if (account != null) await _open(account);
  }

  Future<void> signIn(Account account) async {
    final old = session;
    if (old != null) {
      final same =
          old.client.account.userId == account.userId &&
          old.client.server == account.server;
      old.keeper.stop();
      await old.player.close();
      await old.sync.save();
      old.player.dispose();
      session = null;
      same ? await old.downloads.close() : await _erase(old);
    }
    await vault.write(account);
    needsSignIn = false;
    await _open(account);
    notifyListeners();
  }

  Future<void> _open(Account account) async {
    final store = JsonStore(Directory(p.join(dir.path, 'data')));
    final client = AbsClient(
      account,
      httpClient: httpClient,
      onAccountChanged: vault.write,
      onSignedOut: () {
        needsSignIn = true;
        notifyListeners();
      },
    );
    final library = LibraryStore(client, store);
    final downloads = Downloads(client, store, transfers, dir);
    final sync = ProgressSync(client, store, device: settings.device);
    await Future.wait([library.loadCached(), downloads.load(), sync.load()]);
    final player = PlayerController(
      engine: engine,
      client: client,
      library: library,
      downloads: downloads,
      sync: sync,
      settings: settings,
      history: History(
        client,
        store,
        deviceId: settings.device['deviceId'] as String?,
      ),
      shakes: shakes,
    );
    session = UserSession(
      client: client,
      library: library,
      downloads: downloads,
      sync: sync,
      player: player,
      keeper: AutoDownloads(
        player: player,
        library: library,
        downloads: downloads,
        settings: settings,
      )..start(),
    );
    // Listening from the last trip offline goes up before fresh progress
    // comes down.
    unawaited(sync.flush().whenComplete(library.refresh));
    unawaited(downloads.resume());
  }

  Future<void> signOut() async {
    final s = session;
    if (s == null) return;
    s.keeper.stop();
    await s.player.close();
    try {
      await s.sync.flush();
      await s.client.logout();
    } catch (_) {
      // Signing out works offline too.
    }
    session = null;
    needsSignIn = false;
    await vault.write(null);
    notifyListeners();
    s.player.dispose();
    await _erase(s);
  }

  Future<void> _erase(UserSession s) async {
    await s.downloads.clear();
    await JsonStore(Directory(p.join(dir.path, 'data'))).clear();
  }
}
