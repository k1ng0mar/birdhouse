import 'package:birdhouse/format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('formatDate', () {
    test('renders day, short month and year', () {
      expect(formatDate(DateTime(2027, 1, 3)), '3 Jan 2027');
      expect(formatDate(DateTime(2026, 12, 31)), '31 Dec 2026');
      expect(formatDate(DateTime(2028, 2, 29)), '29 Feb 2028');
    });
  });

  group('formatDayTime', () {
    test('drops the year and adds a 24h clock', () {
      expect(formatDayTime(DateTime(2027, 1, 3, 19, 5)), '3 Jan, 19:05');
      expect(formatDayTime(DateTime(2027, 6, 9, 0, 7)), '9 Jun, 00:07');
    });
  });

  group('formatWeekdayTime', () {
    test('prefixes the weekday', () {
      // 3 Jan 2027 is a Sunday.
      expect(
        formatWeekdayTime(DateTime(2027, 1, 3, 19, 0)),
        'Sun 3 Jan, 19:00',
      );
      // 4 Jan 2027 is a Monday.
      expect(
        formatWeekdayTime(DateTime(2027, 1, 4, 9, 30)),
        'Mon 4 Jan, 09:30',
      );
    });
  });

  group('formatAgo', () {
    test('steps through the buckets', () {
      final now = DateTime.now();
      expect(formatAgo(now), 'just now');
      expect(formatAgo(now.subtract(const Duration(seconds: 45))), 'just now');
      expect(
        formatAgo(now.subtract(const Duration(minutes: 20))),
        '20 min ago',
      );
      expect(
        formatAgo(now.subtract(const Duration(minutes: 59))),
        '59 min ago',
      );
      expect(formatAgo(now.subtract(const Duration(hours: 3))), '3 h ago');
      expect(formatAgo(now.subtract(const Duration(hours: 25))), 'yesterday');
      expect(formatAgo(now.subtract(const Duration(days: 4))), '4 days ago');
    });
  });

  group('formatCountdown', () {
    test('counts calendar days, not hours', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      expect(formatCountdown(today), 'today');
      expect(formatCountdown(today.add(const Duration(days: 1))), 'tomorrow');
      expect(formatCountdown(today.add(const Duration(days: 3))), 'in 3 days');
      expect(
        formatCountdown(today.subtract(const Duration(days: 1))),
        'passed',
      );
      expect(
        formatCountdown(today.subtract(const Duration(hours: 1))),
        'passed',
      );
    });
  });

  group('formatClock', () {
    test('renders minutes and zero padded seconds', () {
      expect(formatClock(0), '0:00');
      expect(formatClock(5), '0:05');
      expect(formatClock(75), '1:15');
      expect(formatClock(3599), '59:59');
      expect(formatClock(600), '10:00');
    });
  });

  group('formatNumber', () {
    test('groups thousands', () {
      expect(formatNumber(0), '0');
      expect(formatNumber(999), '999');
      expect(formatNumber(1000), '1,000');
      expect(formatNumber(1234), '1,234');
      expect(formatNumber(1234567), '1,234,567');
      expect(formatNumber(123456789), '123,456,789');
    });
  });
}
