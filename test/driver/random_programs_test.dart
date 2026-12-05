@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(10)
library;

import 'package:test/test.dart';

import '../support/programs.dart';
import 'random_async.dart';
import 'random_patterns.dart';
import '../support/hosts.dart';

void main() {
  for (var seed = 0; seed < 4; seed++) {
    test('random patterns, seed $seed', () async {
      await compareGenerated(RandomPatterns(seed).generate());
    }, skip: Host.missing);

    test('random async functions, seed $seed', () async {
      await compareGenerated(RandomAsync(seed).generate());
    }, skip: Host.missing);
  }
}
