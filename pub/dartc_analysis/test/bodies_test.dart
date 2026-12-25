@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/body_comparison.dart';
import 'support/disk.dart';

/// Those that are right here: both parts of the conditional have the type
/// `T & int`, which so is their least upper bound.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/resources/type-system/upper-lower-bounds.md#L75)
const _right = [
  'math.dart:26:42: Kind.conditional T & int instead of T',
  'math.dart:35:42: Kind.conditional T & int instead of T',
];

void main() {
  final sources = DiskSources(Directory.current.uri.resolve('../../'));

  // `dart:io` needs all other libraries but one.
  for (final path in [
    'test/analysis/bodies.dart',
    'pub/dartc_libraries/lib/io/io.dart',
  ]) {
    test('the expressions in $path have their types', () async {
      final root = sources.checkout.resolve(path);
      final result = await compareBodies(sources, root);
      expect(result.different.where((one) => !_right.contains(one)), isEmpty);
      expect(result.missing, hasLength(lessThan(50)));
      expect(result.same, greaterThan(50000));
    });
  }
}
