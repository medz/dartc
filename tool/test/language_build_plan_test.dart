import 'package:dartc_compiler/native.dart';
import 'package:test/test.dart';

import '../../test/support/language_builds.dart';

void main() {
  test('preserves every native mode and every target-specific emission', () {
    // Include no native host, every singleton and every multi-host combination.
    for (var mask = 0; mask < 1 << Target.values.length; mask++) {
      final native = [
        for (final (i, target) in Target.values.indexed)
          if ((1 << i) & mask != 0) target,
      ];
      for (final isLong in [false, true]) {
        for (final emitsOthers in [false, true]) {
          final builds = languageBuilds(
            native,
            isLong: isLong,
            emitsOtherTargets: emitsOthers,
          ).toList();
          final actualRuns = [
            for (final b in builds)
              for (final target in native.where((t) => t.system == b.system))
                (target, b.optimizes, b.collectsAlways),
          ];
          expect(
            actualRuns,
            unorderedEquals([
              for (final target in native) ...[
                (target, false, false),
                (target, true, false),
                if (!isLong) (target, true, true),
              ],
            ]),
          );
          final actualEmits = [
            for (final b in builds)
              for (final target in b.emitOnly)
                (target, b.system, b.optimizes, b.collectsAlways),
          ];
          expect(
            actualEmits,
            unorderedEquals([
              if (emitsOthers)
                for (final target in Target.values.where(
                  (t) => !native.contains(t),
                ))
                  (target, target.system, true, false),
            ]),
          );
          final passes = builds
              .map((b) => (b.system, b.optimizes, b.collectsAlways))
              .toSet();
          expect(passes, hasLength(builds.length), reason: 'repeated lowering');
          expect(
            builds.every(
              (b) =>
                  b.emitOnly.isNotEmpty ||
                  native.any((t) => t.system == b.system),
            ),
            isTrue,
            reason: 'empty lowering pass',
          );
        }
      }
    }
  });
}
