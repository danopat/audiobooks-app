/// Plain data types for the parts of the Audiobookshelf API the app uses.
library;

double _num(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
int _int(Object? v) => _num(v).round();
String _str(Object? v) => v == null ? '' : '$v';
List<Map<String, dynamic>> _maps(Object? v) =>
    v is List ? v.whereType<Map<String, dynamic>>().toList() : const [];

class Library {
  const Library({required this.id, required this.name});
  final String id;
  final String name;

  factory Library.fromJson(Map<String, dynamic> j) =>
      Library(id: _str(j['id']), name: _str(j['name']));
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'mediaType': 'book',
  };
}

class Chapter {
  const Chapter({required this.title, required this.start, required this.end});
  final String title;
  final double start;
  final double end;
  double get duration => end - start;
}

/// One audio file of a book. [start] is where it begins in the whole book.
class Track {
  const Track({
    required this.index,
    required this.ino,
    required this.start,
    required this.duration,
    required this.ext,
    required this.size,
  });
  final int index;
  final String ino;
  final double start;
  final double duration;
  final String ext;
  final int size;
}

class Book {
  Book._(
    this.raw, {
    required this.id,
    required this.libraryId,
    required this.mediaId,
    required this.title,
    required this.subtitle,
    required this.author,
    required this.narrator,
    required this.series,
    required this.description,
    required this.duration,
    required this.addedAt,
    required this.updatedAt,
    required this.hasCover,
    required this.numTracks,
    required this.size,
    required this.chapters,
    required this.tracks,
  });

  /// The server's JSON, kept so a book can be stored for offline use as is.
  final Map<String, dynamic> raw;
  final String id;
  final String libraryId;
  final String mediaId;
  final String title;
  final String subtitle;
  final String author;
  final String narrator;

  /// Every series the book is in, each as "Name" or "Name #2".
  final List<String> series;
  final String description;
  final double duration;
  final int addedAt;
  final int updatedAt;
  final bool hasCover;
  final int numTracks;
  final int size;

  /// Empty unless the book was loaded with its details.
  final List<Chapter> chapters;
  final List<Track> tracks;

  /// The book's number in a series as the server has it, such as "2" or "2.5".
  String? numberIn(String name) {
    for (final s in series) {
      if (parseSeries(s).$1 == name && s != name) {
        return s.substring(name.length + 2);
      }
    }
    return null;
  }

  bool get hasDetails => tracks.isNotEmpty;

  factory Book.fromJson(Map<String, dynamic> j) {
    final media = (j['media'] as Map<String, dynamic>?) ?? const {};
    final meta = (media['metadata'] as Map<String, dynamic>?) ?? const {};
    final duration = _num(media['duration']);
    final tracks = [
      for (final t in _maps(media['tracks']))
        Track(
          index: _int(t['index']),
          ino: _str(t['ino']),
          start: _num(t['startOffset']),
          duration: _num(t['duration']),
          ext: _str((t['metadata'] as Map<String, dynamic>?)?['ext']),
          size: _int((t['metadata'] as Map<String, dynamic>?)?['size']),
        ),
    ];
    var chapters = [
      for (final c in _maps(media['chapters']))
        Chapter(
          title: _str(c['title']),
          start: _num(c['start']),
          end: _num(c['end']),
        ),
    ].where((c) => c.end > c.start).toList();
    if (chapters.isEmpty && tracks.isNotEmpty) {
      chapters = tracks.length > 1
          ? [
              for (final (i, t) in tracks.indexed)
                Chapter(
                  title: 'Part ${i + 1}',
                  start: t.start,
                  end: t.start + t.duration,
                ),
            ]
          : [Chapter(title: _str(meta['title']), start: 0, end: duration)];
    }
    final seriesObjects = _maps(meta['series']);
    final series = seriesObjects.isNotEmpty
        ? [
            for (final s in seriesObjects)
              _str(s['sequence']).isEmpty
                  ? _str(s['name'])
                  : '${s['name']} #${s['sequence']}',
          ]
        : _str(meta['seriesName'])
              .split(', ')
              .where((s) => s.isNotEmpty)
              .toList();
    return Book._(
      j,
      id: _str(j['id']),
      libraryId: _str(j['libraryId']),
      mediaId: _str(media['id']),
      title: _str(meta['title']),
      subtitle: _str(meta['subtitle']),
      author: _str(meta['authorName']),
      narrator: _str(meta['narratorName']),
      series: series,
      description: _str(meta['descriptionPlain'] ?? meta['description'])
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .trim(),
      duration: duration,
      addedAt: _int(j['addedAt']),
      updatedAt: _int(j['updatedAt']),
      hasCover: _str(media['coverPath']).isNotEmpty,
      numTracks: _int(media['numTracks']),
      size: _int(media['size']),
      chapters: chapters,
      tracks: tracks,
    );
  }

  /// Index of the chapter playing at [position].
  int chapterIndexAt(double position) {
    for (var i = chapters.length - 1; i > 0; i--) {
      if (position >= chapters[i].start) return i;
    }
    return 0;
  }

  int trackIndexAt(double position) {
    for (var i = tracks.length - 1; i > 0; i--) {
      if (position >= tracks[i].start) return i;
    }
    return 0;
  }
}

/// Splits "The Expanse #3" into its name and place in the series.
(String, double?) parseSeries(String s) {
  final m = RegExp(r'^(.*) #([\d.]+)$').firstMatch(s);
  return m == null ? (s, null) : (m[1]!, double.tryParse(m[2]!));
}

/// Books by series name, each in reading order.
Map<String, List<Book>> groupBySeries(List<Book> books) {
  final groups = <String, List<(double, Book)>>{};
  for (final b in books) {
    for (final s in b.series) {
      final (name, number) = parseSeries(s);
      (groups[name] ??= []).add((number ?? double.infinity, b));
    }
  }
  return {
    for (final MapEntry(:key, :value) in groups.entries)
      key: [
        for (final (_, b) in value..sort((a, b) => a.$1.compareTo(b.$1))) b,
      ],
  };
}

Map<String, List<Book>> groupByAuthor(List<Book> books) {
  final groups = <String, List<Book>>{};
  for (final b in books) {
    for (final a in b.author.split(', ')) {
      if (a.isNotEmpty) (groups[a] ??= []).add(b);
    }
  }
  return groups;
}

class Progress {
  const Progress({
    required this.itemId,
    required this.currentTime,
    required this.duration,
    required this.isFinished,
    required this.lastUpdate,
    this.finishedAt,
    this.hidden = false,
  });
  final String itemId;
  final double currentTime;
  final double duration;
  final bool isFinished;
  final int lastUpdate;

  /// Null for a book finished on this device until the server answers.
  final int? finishedAt;
  final bool hidden;

  double get fraction => isFinished
      ? 1
      : duration <= 0
      ? 0
      : (currentTime / duration).clamp(0, 1).toDouble();
  double get remaining =>
      (duration - currentTime).clamp(0, double.infinity).toDouble();
  bool get inProgress => !isFinished && !hidden && currentTime > 0;

  factory Progress.fromJson(Map<String, dynamic> j) => Progress(
    itemId: _str(j['libraryItemId']),
    currentTime: _num(j['currentTime']),
    duration: _num(j['duration']),
    isFinished: j['isFinished'] == true,
    lastUpdate: _int(j['lastUpdate']),
    finishedAt: j['finishedAt'] == null ? null : _int(j['finishedAt']),
    hidden: j['hideFromContinueListening'] == true,
  );
  Map<String, dynamic> toJson() => {
    'libraryItemId': itemId,
    'currentTime': currentTime,
    'duration': duration,
    'isFinished': isFinished,
    'lastUpdate': lastUpdate,
    'finishedAt': finishedAt,
    'hideFromContinueListening': hidden,
  };
}

class Bookmark {
  const Bookmark({
    required this.itemId,
    required this.time,
    required this.title,
  });
  final String itemId;
  final double time;
  final String title;

  factory Bookmark.fromJson(Map<String, dynamic> j) => Bookmark(
    itemId: _str(j['libraryItemId']),
    time: _num(j['time']),
    title: _str(j['title']),
  );
  Map<String, dynamic> toJson() => {
    'libraryItemId': itemId,
    'time': time,
    'title': title,
  };
}

/// Listening that the server has on record.
class PastSession {
  const PastSession({
    required this.deviceId,
    required this.from,
    required this.to,
    required this.listened,
    required this.startedAt,
    required this.updatedAt,
  });
  final String deviceId;
  final double from;
  final double to;
  final double listened;
  final int startedAt;
  final int updatedAt;

  factory PastSession.fromJson(Map<String, dynamic> j) => PastSession(
    deviceId: _str((j['deviceInfo'] as Map?)?['deviceId']),
    from: _num(j['startTime']),
    to: _num(j['currentTime']),
    listened: _num(j['timeListening']),
    startedAt: _int(j['startedAt']),
    updatedAt: _int(j['updatedAt']),
  );
}
