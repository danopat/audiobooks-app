import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'models.dart';

/// The server could not be reached. Work can carry on offline.
class OfflineException implements Exception {
  @override
  String toString() => "Can't reach the server";
}

class ApiException implements Exception {
  ApiException(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

class Account {
  const Account({
    required this.server,
    required this.userId,
    required this.username,
    required this.accessToken,
    this.refreshToken,
  });
  final String server;
  final String userId;
  final String username;
  final String accessToken;

  /// Null on servers older than 2.26, whose access tokens do not expire.
  final String? refreshToken;

  factory Account.fromLogin(String server, Map<String, dynamic> body) {
    final user = body['user'] as Map<String, dynamic>;
    return Account(
      server: server,
      userId: '${user['id']}',
      username: '${user['username']}',
      accessToken: '${user['accessToken'] ?? user['token']}',
      refreshToken: user['refreshToken'] as String?,
    );
  }
  factory Account.fromJson(Map<String, dynamic> j) => Account(
    server: j['server'] as String,
    userId: j['userId'] as String,
    username: j['username'] as String,
    accessToken: j['accessToken'] as String,
    refreshToken: j['refreshToken'] as String?,
  );
  Map<String, dynamic> toJson() => {
    'server': server,
    'userId': userId,
    'username': username,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
  };
}

/// When a token stops working, or null when it does not say.
DateTime? tokenExpiry(String token) {
  try {
    final part = base64Url.normalize(token.split('.')[1]);
    final exp = (jsonDecode(utf8.decode(base64Url.decode(part))) as Map)['exp'];
    return DateTime.fromMillisecondsSinceEpoch((exp as int) * 1000);
  } catch (_) {
    return null;
  }
}

/// Addresses to try, in order, for what the person typed. An address without
/// http:// or https:// only falls back to plain http on a home network, so a
/// password is never sent unencrypted over the internet by surprise.
List<String> serverCandidates(String input) {
  var s = input.trim();
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  if (s.isEmpty) return const [];
  if (RegExp(r'^https?://', caseSensitive: false).hasMatch(s)) return [s];
  final host = Uri.tryParse('http://$s')?.host ?? '';
  return ['https://$s', if (isPrivateHost(host)) 'http://$s'];
}

bool isPrivateHost(String host) {
  final ip = InternetAddress.tryParse(host);
  if (ip == null) {
    return host.isNotEmpty &&
        (!host.contains('.') ||
            host.endsWith('.local') ||
            host.endsWith('.lan') ||
            host.endsWith('.home.arpa'));
  }
  if (ip.isLoopback || ip.isLinkLocal) return true;
  final b = ip.rawAddress;
  if (ip.type == InternetAddressType.IPv6) return (b[0] & 0xfe) == 0xfc;
  return b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] < 32) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 100 && b[1] >= 64 && b[1] < 128); // Tailscale and CGNAT
}

class AbsClient {
  AbsClient(
    this._account, {
    http.Client? httpClient,
    this.onAccountChanged,
    this.onSignedOut,
  }) : _http = httpClient ?? http.Client();

  final http.Client _http;
  Account _account;
  Account get account => _account;
  String get server => _account.server;

  /// Called with new tokens, which replace the old ones and must be saved.
  final Future<void> Function(Account)? onAccountChanged;

  /// Called when the server no longer accepts this sign-in.
  final void Function()? onSignedOut;
  Future<void>? _refreshing;

  static const _timeout = Duration(seconds: 20);

  static Future<T> _online<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on SocketException {
      throw OfflineException();
    } on TimeoutException {
      throw OfflineException();
    } on http.ClientException {
      throw OfflineException();
    } on HandshakeException {
      throw OfflineException();
    }
  }

  /// Finds the server at [input]. Sends no sign-in details.
  static Future<String> findServer(
    String input, {
    http.Client? httpClient,
  }) async {
    final client = httpClient ?? http.Client();
    for (final base in serverCandidates(input)) {
      try {
        final r = await client
            .get(Uri.parse('$base/status'))
            .timeout(const Duration(seconds: 8));
        final body = jsonDecode(r.body);
        if (r.statusCode == 200 &&
            body is Map &&
            body['app'] == 'audiobookshelf') {
          final methods = body['authMethods'];
          if (methods is List && !methods.contains('local')) {
            throw ApiException(
              0,
              'This server only allows single sign-on, which the app does not support yet.',
            );
          }
          return base;
        }
      } on ApiException {
        rethrow;
      } catch (_) {
        // Not at this address; try the next one.
      }
    }
    throw ApiException(
      0,
      'No Audiobookshelf server found at that address. If it uses plain http, include http:// in the address.',
    );
  }

  static Future<Account> login(
    String server,
    String username,
    String password, {
    http.Client? httpClient,
  }) => _online(() async {
    final r = await (httpClient ?? http.Client())
        .post(
          Uri.parse('$server/login'),
          headers: {
            'content-type': 'application/json',
            'x-return-tokens': 'true',
          },
          body: jsonEncode({'username': username, 'password': password}),
        )
        .timeout(_timeout);
    if (r.statusCode == 401) {
      throw ApiException(401, 'Wrong username or password.');
    }
    if (r.statusCode == 429) {
      throw ApiException(429, 'Too many tries. Wait a few minutes.');
    }
    if (r.statusCode != 200) {
      throw ApiException(
        r.statusCode,
        'The server answered with an error (${r.statusCode}).',
      );
    }
    return Account.fromLogin(
      server,
      jsonDecode(r.body) as Map<String, dynamic>,
    );
  });

  Future<void> _refresh() => _refreshing ??= () async {
    try {
      final token = _account.refreshToken;
      if (token == null) {
        onSignedOut?.call();
        throw ApiException(401, 'Please sign in again.');
      }
      final r = await _http
          .post(
            Uri.parse('$server/auth/refresh'),
            headers: {'x-refresh-token': token},
          )
          .timeout(_timeout);
      if (r.statusCode == 401) {
        onSignedOut?.call();
        throw ApiException(401, 'Please sign in again.');
      }
      if (r.statusCode != 200) {
        throw ApiException(
          r.statusCode,
          "The server couldn't renew the sign-in.",
        );
      }
      _account = Account.fromLogin(
        server,
        jsonDecode(r.body) as Map<String, dynamic>,
      );
      await onAccountChanged?.call(_account);
    } finally {
      _refreshing = null;
    }
  }();

  /// The account with an access token good for most of an hour, for work the
  /// phone does by itself later.
  Future<Account> freshAccount({bool always = false}) => _online(() async {
    final left = _account.refreshToken == null
        ? null
        : tokenExpiry(_account.accessToken)?.difference(DateTime.now());
    if (always || (left != null && left < const Duration(minutes: 50))) {
      await _refresh();
    }
    return _account;
  });

  /// Sends a request, renewing the hour-long access token when it has expired.
  Future<http.StreamedResponse> send(
    String method,
    String path, {
    Object? body,
    Map<String, String> headers = const {},
  }) => _online(() async {
    for (var attempt = 0; ; attempt++) {
      final used = _account.accessToken;
      final req = http.Request(method, Uri.parse('$server$path'));
      req.headers.addAll({'authorization': 'Bearer $used', ...headers});
      if (body != null) {
        req.headers['content-type'] = 'application/json';
        req.body = jsonEncode(body);
      }
      final r = await _http.send(req).timeout(_timeout);
      if (r.statusCode != 401) return r;
      await r.stream.drain<void>();
      if (attempt > 0) throw ApiException(401, 'Please sign in again.');
      // Another request may have renewed the token in the meantime.
      if (_account.accessToken == used) await _refresh();
    }
  });

  Future<dynamic> _json(String method, String path, {Object? body}) =>
      _online(() async {
        final r = await send(method, path, body: body);
        final text = await r.stream.bytesToString().timeout(_timeout);
        if (r.statusCode >= 400) {
          throw ApiException(
            r.statusCode,
            'The server answered with an error (${r.statusCode}).',
          );
        }
        try {
          return jsonDecode(text);
        } on FormatException {
          return null; // Many endpoints answer just "OK".
        }
      });

  Future<List<Library>> libraries() async {
    final j = await _json('GET', '/api/libraries') as Map<String, dynamic>;
    return [
      for (final l in j['libraries'] as List)
        if ((l as Map)['mediaType'] == 'book')
          Library.fromJson(l.cast<String, dynamic>()),
    ];
  }

  Future<List<Book>> books(String libraryId) async {
    final j = await _json(
      'GET',
      '/api/libraries/$libraryId/items?minified=1&limit=0',
    ) as Map<String, dynamic>;
    return [
      for (final b in j['results'] as List)
        Book.fromJson(b as Map<String, dynamic>),
    ];
  }

  Future<Book> book(String id) async => Book.fromJson(
    await _json('GET', '/api/items/$id?expanded=1') as Map<String, dynamic>,
  );

  Future<(List<Progress>, List<Bookmark>)> me() async {
    final j = await _json('GET', '/api/me') as Map<String, dynamic>;
    return (
      [
        for (final p in (j['mediaProgress'] as List?) ?? const [])
          if ((p as Map)['episodeId'] == null)
            Progress.fromJson(p.cast<String, dynamic>()),
      ],
      [
        for (final b in (j['bookmarks'] as List?) ?? const [])
          Bookmark.fromJson((b as Map).cast<String, dynamic>()),
      ],
    );
  }

  Future<Progress?> progress(String itemId) async {
    try {
      return Progress.fromJson(
        await _json('GET', '/api/me/progress/$itemId') as Map<String, dynamic>,
      );
    } on ApiException catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<void> setFinished(String itemId, bool finished) => _json(
    'PATCH',
    '/api/me/progress/$itemId',
    body: {'isFinished': finished},
  );

  Future<void> addBookmark(String itemId, int time, String title) => _json(
    'POST',
    '/api/me/item/$itemId/bookmark',
    body: {'time': time, 'title': title},
  );

  Future<void> renameBookmark(String itemId, double time, String title) =>
      _json(
        'PATCH',
        '/api/me/item/$itemId/bookmark',
        body: {'time': time, 'title': title},
      );

  /// The latest listening to one book, on all devices.
  Future<List<PastSession>> sessions(String itemId) async {
    final j = await _json(
      'GET',
      '/api/me/item/listening-sessions/$itemId?itemsPerPage=50',
    ) as Map<String, dynamic>;
    return [
      for (final s in (j['sessions'] as List?) ?? const [])
        PastSession.fromJson(s as Map<String, dynamic>),
    ];
  }

  Future<void> removeBookmark(String itemId, double time) => _json(
    'DELETE',
    '/api/me/item/$itemId/bookmark/${time == time.roundToDouble() ? time.round() : time}',
  );

  /// Opens a stream and returns the address of each track, by track index.
  /// These addresses carry no token, so they keep working in long sessions.
  Future<Map<int, Uri>> openStream(
    String itemId,
    Map<String, dynamic> device,
  ) async {
    final j = await _json(
      'POST',
      '/api/items/$itemId/play',
      body: {
        'deviceInfo': device,
        'forceDirectPlay': true,
        'mediaPlayer': 'just_audio',
      },
    ) as Map<String, dynamic>;
    return {
      for (final t in j['audioTracks'] as List)
        (t as Map)['index'] as int: Uri.parse(
          '$server/public/session/${j['id']}/track/${t['index']}',
        ),
    };
  }

  /// Reports listening. Sending the same session again updates it.
  Future<void> syncSession(Map<String, dynamic> session) =>
      _json('POST', '/api/session/local', body: session);

  Future<Map<String, dynamic>> stats() async =>
      await _json('GET', '/api/me/listening-stats') as Map<String, dynamic>;

  Future<void> logout() async {
    final token = _account.refreshToken;
    await _online(
      () => _http
          .post(
            Uri.parse('$server/logout'),
            headers: {
              'authorization': 'Bearer ${_account.accessToken}',
              'x-refresh-token': ?token,
            },
          )
          .timeout(const Duration(seconds: 5)),
    );
  }

  Uri coverUrl(Book b, {int width = 600}) => Uri.parse(
    '$server/api/items/${b.id}/cover?width=$width&ts=${b.updatedAt}',
  );
}
