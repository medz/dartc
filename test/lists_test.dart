@Tags(['native'])
library;

import 'dart:io';

import 'package:test/test.dart';

import 'support/compile.dart';

void main() {
  setUpAll(setUpFixtures);
  for (final (name, bodies, answers) in [
    (
      'access',
      {'total', 'store', 'append', 'read', 'removed', 'check', 'main'},
      [_access(3, 54, 43), _access(4, 61, 44)],
    ),
    (
      'elements',
      {'build', 'sum', 'main'},
      [
        '499500\n1499500\n1.5 -0.0\ntrue true false\nab1000水 3\n$_mixed',
        '500500\n1500500\n1.5 -0.0\ntrue false false\nab1001水 3\n$_mixed',
      ],
    ),
    (
      'places',
      {'Shelf.put', 'ones', 'marked', 'main'},
      [
        '1002 500\n1002 8\n6\n2\n3 3 2\n1 12\n2 true false\ntrue false\n',
        '1003 500\n1003 8\n6\n2\n3 3 2\n1 12\n1 true false\ntrue false\n',
      ],
    ),
  ]) {
    final source = File('test/lists/$name.dart').absolute;
    test(
      '$name survives collection with and without MIR simplification',
      () async {
        for (final simplify in [true, false]) {
          final exe = await build(
            source.path,
            options: CompileOptions(
              target: target,
              optimizations: {
                for (final opt in Optimization.values)
                  if (simplify || opt != Optimization.simplifyMir) opt,
              },
              collectsAlways: true,
            ),
            contract: SsaExecutableContract(
              requiredBodies: {
                for (final body in bodies)
                  (library: source.uri.toString(), name: body),
              },
            ),
          );
          await _check(exe, answers);
        }
      },
    );
    test('$name runs through the default and strict commands', () async {
      final dir = await Directory.systemTemp.createTemp('dartc-lists-');
      addTearDown(() => dir.delete(recursive: true));
      final exe = '${dir.path}/list';
      for (final strict in [false, true]) {
        final result = await command([
          source.path,
          if (strict) '--only-ssa',
          '--report-backend',
          '-o',
          exe,
        ]);
        expect(result, (
          code: 0,
          output: 'backend=ssa target=${target.label.replaceAll('_', '-')}\n',
          errors: '',
        ));
        await _check(exe, answers);
      }
    });
  }

  test('a program that SSA cannot finish keeps its lists', () async {
    final dir = await Directory.systemTemp.createTemp('dartc-lists-');
    addTearDown(() => dir.delete(recursive: true));
    final exe = '${dir.path}/list';
    final result = await command(['test/lists/fallback.dart', '-o', exe]);
    expect((result.code, result.errors), (0, ''));
    await _check(exe, ['a!b!\n']);
  });
  for (final MapEntry(key: name, value: (source, answers))
      in _aliases.entries) {
    test(name, () async {
      final dir = await Directory.systemTemp.createTemp('dartc-lists-');
      addTearDown(() => dir.delete(recursive: true));
      final program = File('${dir.path}/list.dart')..writeAsStringSync(source);
      final exe = '${dir.path}/list';
      final result = await command([program.path, '-o', exe]);
      expect((result.code, result.errors), (0, ''));
      await _check(exe, answers);
    });
  }
}

/// Neither a choice between lists of different types nor a nested function
/// knows how the list it holds is laid out.
const _aliases = {
  'a chosen list grows through another name': (
    '''
void main(List<String> args) {
  final xs = <int>[1];
  final ys = args.isEmpty ? xs : <String>['x'];
  xs.add(2);
  print(ys.length);
}
''',
    ['2\n', '1\n'],
  ),
  'a nested function reads a const list': (
    '''
void main() {
  final xs = const <int>[1];
  int length() => xs.length;
  print(length());
}
''',
    ['1\n'],
  ),
  'a cast gives the same list': (
    '''
void main() {
  final xs = <int>[7, 8];
  final ys = xs as List<int>;
  xs.add(9);
  print('\${ys.length} \${ys[1]} \${(xs as List<int>).length}');
}
''',
    ['3 8 3\n'],
  ),
};

const _mixed = '1\ntwo\nnull\n2.5\n4611686018427387904\ntrue\ntrue 3\n';

/// [length] sevens, one of them changed to 40, add up to [fixed]. The other
/// two lists add up to [other] once they have three elements.
String _access(int length, int fixed, int other) =>
    'stored\n40 range range\nrange range\n'
    'unsupported $length $fixed\nunsupported $length $fixed\n'
    'stored\n40 range range\nrange range\n'
    'added 4 ${other + 5}\n5 3 $other\n'
    'unsupported\n40 range range\nunsupported unsupported\n'
    'unsupported 3 $other\nunsupported 3 $other\n'
    'false\nrange 0\n11\n';

Future<void> _check(String exe, List<String> answers) async {
  for (final (n, answer) in answers.indexed) {
    final result = await runTestProgram(exe, arguments: List.filled(n, 'x'));
    expect(result, (exitCode: 0, stdout: answer, stderr: ''));
  }
}
