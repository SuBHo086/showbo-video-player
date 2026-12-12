import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/ui/format.dart';

void main() {
  test('formatTime', () {
    expect(formatTime(Duration.zero), '0:00');
    expect(formatTime(const Duration(seconds: 6)), '0:06');
    expect(formatTime(const Duration(minutes: 12, seconds: 4)), '12:04');
    expect(formatTime(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    expect(formatTime(const Duration(seconds: -5)), '0:00');
  });

  test('formatSize', () {
    expect(formatSize(1000), '1 KB');
    expect(formatSize(350 * 1024 * 1024), '350 MB');
    expect(formatSize((1.4 * 1024 * 1024 * 1024).round()), '1.4 GB');
  });
}
