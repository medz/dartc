import 'package:test/test.dart';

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
        'failures': ['one', 'other'],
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

  test('each verdict says why, and a defect names its issue', () {
    for (final MapEntry(key: name, value: judgment)
        in Judgment.read().entries) {
      expect(judgment.reason, isNotEmpty, reason: name);
      expect(judgment.failures, isNotEmpty, reason: name);
      expect(
        judgment.issue != null,
        judgment.verdict == Verdict.defect,
        reason: name,
      );
      if (judgment.verdict != Verdict.absent) {
        expect(judgment.basis, startsWith('https://'), reason: name);
      }
    }
  });
}
