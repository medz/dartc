@Tags(['native'])
library;

import 'dart:io';

import 'package:dartc_command/dartc_command.dart'
    show Rebuilds, writeExecutable;
import 'package:test/test.dart';

import 'support/compile.dart';

late Directory _directory;

const _user = "import 'a.dart'; void main() => print(use());";

/// Checks that one builder makes the program of each of the [steps], which are
/// files to write and what the program then prints, or the errors that it has.
/// An empty file is none.
void _steps(String name, List<(Map<String, String>, String)> steps) {
  for (final collectsAlways in [false, true]) {
    test('$name${collectsAlways ? ' and collects always' : ''}', () async {
      final main = '${_directory.path}/main.dart';
      final builds = Rebuilds(
        main,
        libraries,
        CompileOptions(target: target),
        collectsAlways: collectsAlways,
      );
      for (final (i, (files, expected)) in steps.indexed) {
        files.forEach((name, text) {
          final file = File('${_directory.path}/$name');
          text.isEmpty ? file.deleteSync() : file.writeAsStringSync(text);
        });
        final program = '${_directory.path}/$i.exe';
        try {
          await writeExecutable((await builds.build()).stream, program);
        } on CompileFailure catch (failure) {
          final told = failure.problems.map((p) => p.message).join('\n');
          expect(told.replaceAll('${_directory.uri}', ''), expected);
          continue;
        }
        final result = await runTestProgram(program);
        expect(result!.stderr, '', reason: 'step $i');
        expect(result.exitCode, 0, reason: 'step $i');
        expect(result.stdout.replaceAll('\r\n', '\n'), '$expected\n');
      }
    });
  }
}

void main() {
  setUp(() {
    final made = Directory.systemTemp.createTempSync('dartc-rebuilds-');
    // As the messages have it.
    _directory = Directory(made.resolveSymbolicLinksSync());
    addTearDown(() => _directory.deleteSync(recursive: true));
  });

  const shapes = '''
abstract class Shape { num get area; }
class Square implements Shape { final int side; Square(this.side);
  num get area => side * side; }
''';
  const main = '''
import 'shapes.dart';
void main() => print([for (final s in shapes) '\${s.area} \${s is Square}']);
List<Shape> get shapes => [Square(2)];
''';
  _steps('a program grows and shrinks', [
    ({'shapes.dart': shapes, 'main.dart': main}, '[4 true]'),
    ({}, '[4 true]'),
    ({'shapes.dart': shapes.replaceFirst('side *', '1 + side *')}, '[5 true]'),
    (
      {
        'shapes.dart':
            '''
class Circle implements Shape { num get area => 3; }
$shapes
class Large extends Square { Large() : super(10); }
''',
        'main.dart': main.replaceFirst(
          'Square(2)',
          'Circle(), Square(2), Large()',
        ),
      },
      '[3 false, 4 true, 100 true]',
    ),
    (
      {
        'shapes.dart': shapes.replaceFirst(
          'final int side;',
          'final String name = "s"; final int side; toString() => name;',
        ),
        'main.dart': main.replaceFirst(r'${s.area}', r'$s'),
      },
      '[s true]',
    ),
    ({'shapes.dart': shapes, 'main.dart': main}, '[4 true]'),
  ]);

  _steps('errors come and go', [
    (
      {'main.dart': "import 'a.dart'; void main() => print(a);"},
      "no file 'a.dart'",
    ),
    ({'a.dart': 'const a = 1;'}, '1'),
    ({'a.dart': 'const b = 1;'}, "no name 'a' here"),
    ({'a.dart': 'const a = [2, "x"];'}, '[2, x]'),
    ({'a.dart': ''}, "no file 'a.dart'"),
    ({'a.dart': 'final a = <int, List<String>>{1: ["y"]};'}, '{1: [y]}'),
  ]);

  _steps('what has no code comes to have some', [
    (
      {
        'main.dart': _user,
        'a.dart': '''
import 'dart:ffi';
void f() {}
Object use() {
  NativeCallable<Void Function()>.isolateGroupBound(f).close();
  return 1;
}
''',
      },
      'not supported yet: calling NativeCallable.isolateGroupBound',
    ),
    ({'a.dart': 'Object use() => 1;'}, '1'),
  ]);

  String callback(String field) =>
      '''
import 'dart:ffi';
final class S extends Struct { $field }
Object? got;
void take(S s) => got = s.x;
Object? use() {
  final made = NativeCallable<Void Function(S)>.isolateLocal(take);
  final s = Struct.create<S>()..x = 3;
  made.nativeFunction.asFunction<void Function(S)>()(s);
  made.close();
  return got;
}
''';
  _steps('C enters a function in another way', [
    ({'main.dart': _user, 'a.dart': callback('@Int64() external int x;')}, '3'),
    ({'a.dart': callback('@Double() external double x;')}, '3.0'),
  ]);

  String variable(String type, String first, String next) =>
      '''
$type v = $first;
void fill(int i) { v = $next; }
Object use() {
  fill(7);
  final others = <Object>[];
  for (var i = 0; i < 3000; i++) { others.add('\$i \$i'); }
  return '\$v \${others.length}';
}
''';
  _steps('a variable comes to hold an object', [
    ({'main.dart': _user, 'a.dart': variable('int', '0', 'i')}, '7 3000'),
    (
      {'a.dart': variable('String', "''", r"'abc $i' * 3")},
      'abc 7abc 7abc 7 3000',
    ),
    ({'a.dart': variable('int', '0', 'i + 1')}, '8 3000'),
  ]);

  const kinds = '''
Object? use() => [
  for (final o in all)
    [o is A<Object>, o is B<Object>, o is C<Object>, o is A<int>]
        .map((b) => b ? 1 : 0).join(),
];
''';
  _steps('generic classes move to other families', [
    (
      {
        'main.dart': _user,
        'a.dart':
            'class A<T> {} class B<T> {} class C<T> {}\n'
            'class D<T> extends A<T> {}\n'
            'final all = <Object>[A<int>(), D<String>(), B<int>()];\n$kinds',
      },
      '[1001, 1000, 0100]',
    ),
    (
      {
        'a.dart':
            'class A<T> {} class B<T> {} class C<T> {}\n'
            'class D<T> extends C<T> {} class E<T> extends B<T> {}\n'
            'class F<T> implements C<T> {} class G<T> implements A<T>, B<T> {}\n'
            'final all = <Object>[A<int>(), D<String>(), B<int>(), E<int>(),\n'
            '  F<int>(), G<int>(), C<double>(), G<String>()];\n$kinds',
      },
      '[1001, 0010, 0100, 0100, 0010, 1101, 0010, 1100]',
    ),
  ]);

  // Nothing mentions what changes in each of these.
  _steps('what a function follows from is elsewhere', [
    (
      {
        'main.dart': _user,
        'a.dart': 'final v = 1; Object use() => [v].runtimeType;',
      },
      'List<int>',
    ),
    (
      {'a.dart': 'final v = 1.5; Object use() => [v].runtimeType;'},
      'List<double>',
    ),
    (
      {'a.dart': 'typedef T = int; Object use() => <T>[].runtimeType;'},
      'List<int>',
    ),
    (
      {'a.dart': 'typedef T = String; Object use() => <T>[].runtimeType;'},
      'List<String>',
    ),
    ({'a.dart': 'f([int n = 1]) => n; Object use() => f();'}, '1'),
    ({'a.dart': 'f([int n = 2]) => n; Object use() => f();'}, '2'),
    ({'a.dart': 'class A {} Object use() => "\${A()}".length == 13;'}, 'false'),
    (
      {
        'a.dart':
            'class A { toString() => "a" * 13; } '
            'Object use() => "\${A()}".length == 13;',
      },
      'true',
    ),
  ]);

  const waits = '''
Stream<int> up(int n) async* {
  for (var i = 0; i < n; i++) { final x = await Future(() => i); yield x; }
}
Iterable<int> down(int n) sync* { while (n > 0) yield n--; }
Future<void> main() async => print([...down(3), ...await up(3).toList()]);
''';
  _steps('functions that wait', [
    ({'main.dart': waits}, '[3, 2, 1, 0, 1, 2]'),
    (
      {
        'main.dart': waits.replaceFirst(
          'yield x;',
          "yield x; yield '\$x'.length;",
        ),
      },
      '[3, 2, 1, 0, 1, 1, 1, 2, 1]',
    ),
    ({'main.dart': waits.replaceFirst('n--', '--n')}, '[2, 1, 0, 0, 1, 2]'),
  ]);

  const fails = '''
void main() {
  try { fail(0); } catch (_, trace) {
    print('\$trace'.trim().split('\\n').map((l) => l.split(':').last).toList());
  }
}
int fail(int n) => throw n;
''';
  _steps('lines of traces move', [
    ({'main.dart': fails}, '[6), 2)]'),
    ({'main.dart': '// A line.\n$fails'}, '[7), 3)]'),
    ({'main.dart': fails.replaceFirst('int fail', '\n\nint fail')}, '[8), 2)]'),
  ]);
}
