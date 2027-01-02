import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';

/// One file to fetch into the app's private folder.
class TransferRequest {
  const TransferRequest({
    required this.bookId,
    required this.bookTitle,
    required this.track,
    required this.url,
    required this.token,
    required this.folder,
    required this.filename,
    this.byItself = false,
  });
  final String bookId;
  final String bookTitle;
  final int track;
  final String url;
  final String token;

  /// Relative to the app's private folder, whose own path can change when the
  /// app is updated.
  final String folder;
  final String filename;

  /// Whether the app chose it, so it must not cost mobile data.
  final bool byItself;
}

enum TransferState { running, complete, failed, cancelled }

class TransferEvent {
  const TransferEvent(
    this.bookId,
    this.track,
    this.state, {
    this.fraction = 0,
    this.status,
    this.noSpace = false,
  });
  final String bookId;
  final int track;
  final TransferState state;
  final double fraction;

  /// The server's answer when it refused the file.
  final int? status;
  final bool noSpace;
}

/// Fetches files, also while the app is not running.
abstract class Transfers {
  Stream<TransferEvent> get events;

  /// Begins reporting, including what happened while the app was closed.
  Future<void> start();
  Future<bool> add(List<TransferRequest> files);

  /// Files still on their way, as (book, track).
  Future<Set<(String, int)>> active();
  Future<void> cancel(String bookId);
  Future<void> cancelAll();
}

/// Hands files to the phone's own download service.
class BackgroundTransfers implements Transfers {
  static const _group = 'books';
  final _events = StreamController<TransferEvent>.broadcast();
  final _downloader = FileDownloader();
  Future<void>? _started;

  @override
  Stream<TransferEvent> get events => _events.stream;

  @override
  Future<void> start() => _started ??= () async {
    await _downloader.configure(
      // One book with a hundred files should not flood a home server.
      globalConfig: (Config.holdingQueue, (3, null, null)),
      // Without this, Android stops a download after some minutes.
      androidConfig: (Config.runInForeground, Config.always),
    );
    if (Platform.isAndroid) {
      _downloader.configureNotificationForGroup(
        _group,
        running: const TaskNotification('Downloading audiobooks', '{progress}'),
        progressBar: true,
        groupNotificationId: _group,
      );
    }
    _downloader.registerCallbacks(
      group: _group,
      taskStatusCallback: _onStatus,
      taskProgressCallback: (u) {
        // Negative values stand for states, which arrive as a status too.
        if (u.progress >= 0 && u.progress < 1) {
          _send(u.task, TransferState.running, fraction: u.progress);
        }
      },
    );
    await _downloader.start(doTrackTasks: false);
  }();

  static (String, int)? _key(Task t) {
    final i = t.metaData.lastIndexOf('/');
    final track = i < 0 ? null : int.tryParse(t.metaData.substring(i + 1));
    return track == null ? null : (t.metaData.substring(0, i), track);
  }

  void _send(
    Task t,
    TransferState state, {
    double fraction = 0,
    int? status,
    bool noSpace = false,
  }) {
    final key = _key(t);
    if (key == null) return;
    _events.add(
      TransferEvent(
        key.$1,
        key.$2,
        state,
        fraction: fraction,
        status: status,
        noSpace: noSpace,
      ),
    );
  }

  void _onStatus(TaskStatusUpdate u) {
    switch (u.status) {
      case TaskStatus.complete:
        _send(u.task, TransferState.complete);
      case TaskStatus.canceled:
        _send(u.task, TransferState.cancelled);
      case TaskStatus.notFound:
        _send(u.task, TransferState.failed, status: 404);
      case TaskStatus.failed:
        final e = u.exception;
        _send(
          u.task,
          TransferState.failed,
          status: e is TaskHttpException
              ? e.httpResponseCode
              : u.responseStatusCode,
          noSpace: e is TaskFileSystemException,
        );
      case TaskStatus.enqueued ||
          TaskStatus.running ||
          TaskStatus.waitingToRetry ||
          TaskStatus.paused:
        break;
    }
  }

  @override
  Future<bool> add(List<TransferRequest> files) async {
    await start();
    if (Platform.isAndroid && !files.every((f) => f.byItself)) {
      // Downloads work without it, but show nothing outside the app.
      const type = PermissionType.notifications;
      final p = _downloader.permissions;
      if (await p.status(type) != PermissionStatus.granted) {
        await p.request(type);
      }
    }
    final added = await _downloader.enqueueAll([
      for (final f in files)
        DownloadTask(
          url: f.url,
          headers: {'authorization': 'Bearer ${f.token}'},
          baseDirectory: BaseDirectory.applicationSupport,
          directory: f.folder,
          filename: f.filename,
          group: _group,
          updates: Updates.statusAndProgress,
          retries: 5,
          requiresWiFi: f.byItself,
          transferHints: {
            if (!f.byItself) TransferHint.userInitiated,
            TransferHint.largeFile,
          },
          displayName: f.bookTitle,
          metaData: '${f.bookId}/${f.track}',
        ),
    ]);
    return added.every((ok) => ok);
  }

  @override
  Future<Set<(String, int)>> active() async => {
    for (final t in await _downloader.allTasks(group: _group)) ?_key(t),
  };

  @override
  Future<void> cancel(String bookId) async {
    final tasks = await _downloader.allTasks(group: _group);
    await _downloader.cancelAll(
      tasks: tasks.where((t) => _key(t)?.$1 == bookId).toList(),
    );
  }

  @override
  Future<void> cancelAll() async {
    await _downloader.cancelAll(group: _group);
  }
}
