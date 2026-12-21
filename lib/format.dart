/// Display labels for dates, times and numbers. One home so every screen
/// spells months, clocks and "ago" the same way. Wire formats (ISO dates
/// for the server) live in api_client.dart.
library;

const monthNames = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

const weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

String _hhmm(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:'
    '${d.minute.toString().padLeft(2, '0')}';

/// "3 Jan 2027".
String formatDate(DateTime d) =>
    '${d.day} ${monthNames[d.month - 1]} ${d.year}';

/// "19:00".
String formatTime(DateTime d) => _hhmm(d);

/// "3 Jan, 19:00": when a note was left or a promise moved.
String formatDayTime(DateTime d) =>
    '${d.day} ${monthNames[d.month - 1]}, ${_hhmm(d)}';

/// "Sat 3 Jan, 19:00": when a plan starts.
String formatWeekdayTime(DateTime d) =>
    '${weekdayNames[d.weekday - 1]} ${formatDayTime(d)}';

/// "just now", "20 min ago", "3 h ago", "yesterday", "4 days ago".
String formatAgo(DateTime then) {
  final diff = DateTime.now().difference(then);
  if (diff.inMinutes < 1) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  if (diff.inDays == 1) return 'yesterday';
  return '${diff.inDays} days ago';
}

/// Calendar days to [d]: "today", "tomorrow", "in 3 days", "passed".
String formatCountdown(DateTime d) {
  final now = DateTime.now();
  final days = DateTime(
    d.year,
    d.month,
    d.day,
  ).difference(DateTime(now.year, now.month, now.day)).inDays;
  if (days >= 1) return days == 1 ? 'tomorrow' : 'in $days days';
  if (days == 0) return 'today';
  return 'passed';
}

/// Game clocks: 75 seconds becomes "1:15".
String formatClock(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

/// Thousands separators for board scores: 1234 becomes "1,234".
String formatNumber(int value) {
  final digits = '$value';
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
