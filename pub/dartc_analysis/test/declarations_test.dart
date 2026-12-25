@Timeout(Duration(minutes: 2))
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/comparison.dart';
import 'support/disk.dart';

void main() {
  final sources = DiskSources(Directory.current.uri.resolve('../../'));

  // `dart:io` needs all other libraries but one.
  for (final path in [
    'test/analysis/declarations.dart',
    'pub/dartc_libraries/lib/io/io.dart',
    'pub/dartc_libraries/lib/developer/developer.dart',
  ]) {
    test('the declarations of $path have their types', () async {
      final root = sources.checkout.resolve(path);
      final result = await compareDeclarations(sources, root);
      expect(result.different, isEmpty);
      expect(result.same, greaterThan(5000));
    });
  }
}
