double _num(Object? v) => v is num ? v.toDouble() : 0;

/// What the server knows about the person's listening, on all devices.
class ListeningStats {
  ListeningStats(this.days, this.total, this.books);

  /// Seconds listened by day, as "2027-01-31".
  final Map<String, double> days;
  final double total;

  /// The books listened to, as (id, title, seconds), the most first.
  final List<(String, String, double)> books;

  factory ListeningStats.fromJson(Map<String, dynamic> j) => ListeningStats(
    {
      for (final MapEntry(:key, :value)
          in ((j['days'] as Map?) ?? const {}).entries)
        '$key': _num(value),
    },
    _num(j['totalTime']),
    [
      for (final b in ((j['items'] as Map?) ?? const {}).values)
        if (b is Map && _num(b['timeListening']) >= 60)
          (
            '${b['id']}',
            '${(b['mediaMetadata'] as Map?)?['title'] ?? ''}',
            _num(b['timeListening']),
          ),
    ]..sort((a, b) => b.$3.compareTo(a.$3)),
  );

  static String _month(DateTime d) =>
      '${d.year}-${'${d.month}'.padLeft(2, '0')}';
  static String _day(DateTime d) =>
      '${_month(d)}-${'${d.day}'.padLeft(2, '0')}';

  double onDay(DateTime d) => days[_day(d)] ?? 0;

  /// The seven days up to [today].
  List<(DateTime, double)> week(DateTime today) => [
    for (var i = 6; i >= 0; i--)
      if (DateTime(today.year, today.month, today.day - i) case final d)
        (d, onDay(d)),
  ];

  /// The twelve months up to the one of [today].
  List<(DateTime, double)> year(DateTime today) => [
    for (var i = 11; i >= 0; i--)
      if (DateTime(today.year, today.month - i) case final m)
        (
          m,
          days.entries
              .where((e) => e.key.startsWith(_month(m)))
              .fold(0.0, (sum, e) => sum + e.value),
        ),
  ];

  /// Days in a row with at least a minute of listening. Today counts once
  /// there is some, and does not break the row before that.
  int streak(DateTime today) {
    bool on(int ago) =>
        onDay(DateTime(today.year, today.month, today.day - ago)) >= 60;
    var ago = on(0) ? 0 : 1, n = 0;
    while (on(ago)) {
      ago++;
      n++;
    }
    return n;
  }
}
