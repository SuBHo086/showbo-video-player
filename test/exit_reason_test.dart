import 'package:flutter_test/flutter_test.dart';
import 'package:showbo/platform/device.dart';

void main() {
  test('a recorded exit reads as one plain line per fact', () {
    final t = DateTime(2026, 12, 14, 9, 30).millisecondsSinceEpoch;
    expect(
      Device.describeExit({'reason': 5, 'time': t, 'rssKb': 512000, 'description': 'crash', 'trace': null}),
      '2026-12-14 09:30:00  crashed (video engine / native code)\nmemory in use: 500 MB\ncrash',
    );
    expect(Device.describeExit({'reason': 3, 'time': t, 'rssKb': 0, 'description': ''}), '2026-12-14 09:30:00  ran out of memory (Android closed it)');
    expect(Device.describeExit({'reason': 99, 'time': t}), '2026-12-14 09:30:00  reason 99');
  });
}
