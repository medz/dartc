@Tags(['native'])
library;

import 'dart:io';

import 'package:dartc_fuzz/fuzz.dart';
import 'package:test/test.dart';

/// The compiler checks its asserts here, which it does not where it is used. A
/// program whose intermediate form is wrong fails even if it happens to run
/// right.
void main() {
  test('dartc agrees with the official dart on generated programs', () async {
    final work = Directory.systemTemp.createTempSync('dartc-fuzz-');
    addTearDown(() => work.deleteSync(recursive: true));
    final judge = Judge(work);
    var seed = 0;
    Future<void> judgeTheRest() async {
      while (seed < 60) {
        final own = seed++, program = generate(own);
        switch (await judge.judge(program)) {
          case Agreed() || Refused():
            break;
          case Invalid(errors: final reason) ||
              Disagreed(difference: final reason):
            fail('Seed $own: $reason\n$program');
        }
      }
    }

    // Most of the time goes to the official dart, in processes of its own.
    await [for (var i = 0; i < 4; i++) judgeTheRest()].wait;
  }, timeout: const Timeout(Duration(minutes: 10)));
}
