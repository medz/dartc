import 'package:test/test.dart';

import '../tool/src/size.dart';

void main() {
  test('binary units round at the precision shown', () {
    expect(formatSize(0), '0 B');
    expect(formatSize(1023), '1023 B');
    const units = ['KiB', 'MiB', 'GiB', 'TiB', 'PiB', 'EiB'];
    for (final (i, unit) in units.indexed) {
      final scale = 1 << (10 * (i + 1));
      expect(formatSize(scale), '1 $unit');
      expect(formatSize(scale + scale ~/ 2), '1.5 $unit');
      if (scale > 1024) expect(formatSize(scale - 1), '1 $unit');
    }
  });
}
