import 'package:dartc/compiler_api.dart';
import 'package:test/test.dart';

void main() {
  test('a problem shows the source that is wrong', () {
    const problem = SourceProblem(
      '/a/b.dart',
      3,
      9,
      'no name',
      text: '\tfoo(\t bar, 1);',
      length: 3,
    );
    expect(problem.describe('/a'), '''
b.dart:3:9: error: no name
  foo(\t bar, 1);
      \t  ^^^''');
    expect('$problem', startsWith('/a/b.dart:3:9: error: '));
  });

  test('marks are below characters that take two places', () {
    const problem = SourceProblem('b', 1, 3, 'c', text: '中文 d', length: 2);
    expect('$problem', endsWith('\n  中文 d\n      ^^'));
  });

  test('several problems are counted', () {
    const problem = SourceProblem('b', 1, 1, 'c');
    expect('${CompileFailure([problem])}', 'b:1:1: error: c');
    expect(
      '${CompileFailure([problem, problem])}',
      'b:1:1: error: c\nb:1:1: error: c\n2 errors',
    );
  });
}
