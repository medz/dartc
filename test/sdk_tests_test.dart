import 'package:test/test.dart';

import '../tool/sdk_tests/issues.dart';
import '../tool/sdk_tests/libraries.dart';
import '../tool/sdk_tests/results.dart';
import '../tool/sdk_tests/upstream.dart';

void main() {
  test('a file with several tests gives a program for each', () {
    final variants = splitVariants('''
a();
b(); //# 01: ok
c(); //# 02: compile-time error
d(); //# 02: continued''');
    expect(
      variants.map((key, value) => MapEntry(key, value.source.split('\n'))),
      {
        'none': ['a();', '', '', ''],
        '01': ['a();', 'b(); //# 01: ok', '', ''],
        '02': [
          'a();',
          '',
          'c(); //# 02: compile-time error',
          'd(); //# 02: continued',
        ],
      },
    );
    expect(variants['02']!.outcomes, {'compile-time error'});
  });

  test('a program that only marks warnings has to build', () {
    expect(marksErrors('  // [analyzer] STATIC_WARNING.DEAD_CODE'), isFalse);
    expect(marksErrors('  // [analyzer] SYNTACTIC_ERROR.EXPECTED'), isTrue);
    expect(marksErrors('  // [cfe] Not a type.'), isTrue);
  });

  test('a change runs the tests of each library that holds or imports it', () {
    expect(affectedAreas(['io/socket.dart']), {'standalone'});
    expect(
      affectedAreas(['utf8.dart']),
      containsAll(['corelib', 'lib/convert']),
    );
    expect(affectedAreas(['compression/inflater.dart']), {'standalone'});
  });

  test('a verdict ends when the test or its failure changes', () {
    final judgments = {
      'corelib/a_test': Judgment({
        'digest': '1',
        'failures': ['one', 'other', 'frames: #0 a…'],
        'verdict': 'detail',
        'reason': 'It is not described.',
      }),
    };
    List<String> open(String digest, String? failure) => [
      ...unjudged(
        Results(
          release: '3.14.0',
          commit: '',
          dartc: '',
          tests: {
            'corelib/a_test': (
              digest: digest,
              outcome: failure == null ? Outcome.pass : Outcome.fail,
              failure: failure,
            ),
          },
        ),
        judgments,
      ).keys,
    ];
    expect(open('1', 'other'), isEmpty);
    expect(open('1', null), isEmpty);
    expect(open('1', 'new'), ['corelib/a_test']);
    expect(open('1', 'frames: #0 a, #1 main'), isEmpty);
    expect(open('1', 'frames: #0 b'), ['corelib/a_test']);
    expect(open('1', 'one more'), ['corelib/a_test']);
    expect(open('2', 'one'), ['corelib/a_test']);
  });

  test('a failure that has an issue runs again', () {
    Judgment judgment(String verdict) => Judgment({
      'digest': '1',
      'failures': ['one'],
      'verdict': verdict,
      'reason': '',
    });
    TestResult result(Outcome outcome, [String? failure]) =>
        (digest: '1', outcome: outcome, failure: failure);
    final results = Results(
      release: '3.14.0',
      commit: '',
      dartc: '',
      tests: {
        'passes': result(Outcome.pass),
        'defect': result(Outcome.fail, 'one'),
        'fixed defect': result(Outcome.pass),
        'detail': result(Outcome.fail, 'one'),
        'other detail': result(Outcome.fail, 'two'),
        'not judged': result(Outcome.fail, 'one'),
        'official': result(Outcome.official, 'one'),
      },
    );
    expect(
      unsettled(results, {
        'defect': judgment('defect'),
        'fixed defect': judgment('defect'),
        'detail': judgment('detail'),
        'other detail': judgment('detail'),
      }),
      {'defect', 'other detail', 'not judged'},
    );
  });

  test('a test keeps one issue, which a fix or a verdict closes', () {
    Judgment judgment(String verdict) => Judgment({
      'digest': '1',
      'failures': ['one'],
      'verdict': verdict,
      'reason': 'Why.',
    });
    Results results(Outcome outcome, [String? failure]) => Results(
      release: '3.14.0',
      commit: '',
      dartc: 'abc',
      tests: {'a_test': (digest: '1', outcome: outcome, failure: failure)},
    );
    final fails = results(Outcome.fail, 'one');
    final began = DateTime.utc(2026, 1, 1, 12);
    final body = steps(fails, {}, {}, began).single.body!;
    Issue issue({
      bool isOpen = true,
      bool waits = true,
      String? text,
      int closedAfter = -60,
    }) => (
      number: 7,
      body: text ?? body,
      isOpen: isOpen,
      waits: waits,
      closed: isOpen ? null : began.add(Duration(minutes: closedAfter)),
    );
    List<(Change, int?, bool?, bool)> plan(
      Results results,
      String? verdict,
      Issue? issue,
    ) => [
      for (final step in steps(
        results,
        {'a_test': ?verdict == null ? null : judgment(verdict)},
        {'a_test': ?issue},
        began,
      ))
        (step.change, step.number, step.waits, step.body != null),
    ];

    // A failure opens an issue once, and a defect keeps it open.
    expect(plan(fails, null, null), [(Change.create, null, true, true)]);
    expect(plan(fails, null, issue()), isEmpty);
    expect(plan(fails, 'defect', issue()), [(Change.update, 7, false, false)]);
    expect(plan(fails, 'defect', issue(waits: false)), isEmpty);
    expect(plan(fails, 'defect', null), [(Change.create, null, false, true)]);
    // It closes with the fix, or with a verdict that changes nothing.
    final passes = results(Outcome.pass);
    expect(plan(passes, null, issue()), [(Change.close, 7, null, false)]);
    expect(plan(fails, 'detail', issue()), [(Change.close, 7, null, false)]);
    expect(plan(passes, null, issue(isOpen: false)), isEmpty);
    expect(plan(fails, 'detail', issue(isOpen: false)), isEmpty);
    // A test that fails again, or in another way, has the same issue.
    expect(plan(fails, null, issue(isOpen: false, waits: false)), [
      (Change.reopen, 7, true, false),
    ]);
    final other = results(Outcome.fail, 'two');
    expect(plan(other, 'detail', issue(isOpen: false)), [
      (Change.reopen, 7, null, true),
    ]);
    expect(plan(other, null, issue()), [(Change.update, 7, null, true)]);
    // Results of a run from before a fix do not undo it.
    expect(plan(fails, null, issue(isOpen: false, closedAfter: 3)), isEmpty);
    expect(plan(fails, null, issue(isOpen: false, closedAfter: 0)), [
      (Change.reopen, 7, null, false),
    ]);
    expect(
      steps(fails, {}, {
        'a_test': issue(isOpen: false, closedAfter: 3),
      }, null).single.change,
      Change.reopen,
    );
  });

  test('each verdict says why', () {
    for (final MapEntry(key: name, value: judgment)
        in Judgment.read().entries) {
      expect(judgment.reason, isNotEmpty, reason: name);
      expect(judgment.failures, isNotEmpty, reason: name);
      if (judgment.verdict != Verdict.absent) {
        expect(judgment.basis, startsWith('https://'), reason: name);
      }
    }
  });
}
