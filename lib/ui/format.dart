/// "15h 12m", "8 min" or "under a minute".
String formatLength(double seconds) {
  final m = (seconds / 60).round();
  if (m < 1) return 'under a minute';
  if (m < 60) return '$m min';
  return '${m ~/ 60}h ${'${m % 60}'.padLeft(2, '0')}m';
}

/// "14:26" or "1:02:09".
String formatClock(double seconds) {
  final s = seconds.isFinite && seconds > 0 ? seconds.floor() : 0;
  final sec = '${s % 60}'.padLeft(2, '0');
  final min = s ~/ 60 % 60;
  return s >= 3600
      ? '${s ~/ 3600}:${'$min'.padLeft(2, '0')}:$sec'
      : '$min:$sec';
}

/// "1x", "1.25x".
String formatSpeed(double v) =>
    '${v.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}x';

String formatSize(int bytes) => bytes >= 1 << 30
    ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB'
    : '${(bytes / (1 << 20)).round()} MB';

const monthNames = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

/// "Today", "Yesterday" or "3 January".
String formatDay(DateTime d, DateTime now) {
  final days = DateTime.utc(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  return switch (days) {
    0 => 'Today',
    1 => 'Yesterday',
    _ =>
      '${d.day} ${monthNames[d.month - 1]}${d.year == now.year ? '' : ' ${d.year}'}',
  };
}
