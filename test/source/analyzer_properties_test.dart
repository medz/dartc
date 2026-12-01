import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/source.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/programs.dart';

/// Native doubles are identical exactly when their IEEE 754 words agree.
int _word(double value) => (ByteData(8)..setFloat64(0, value)).getUint64(0);

const _numbers = <(String, num)>[
  ('0', 0),
  ('-0', 0),
  ('1', 1),
  ('-1', -1),
  ('9007199254740993', 9007199254740993),
  ('0.0', 0.0),
  ('-0.0', -0.0),
  ('1.0', 1.0),
  ('-1.0', -1.0),
  ('9007199254740992.0', 9007199254740992.0),
  ('5e-324', 5e-324),
  ('double.infinity', double.infinity),
  ('-double.infinity', -double.infinity),
  ('double.nan', double.nan),
  ('-double.nan', -double.nan),
];

bool _same(num left, num right) => switch ((left, right)) {
  (int a, int b) => a == b,
  (double a, double b) => _word(a) == _word(b),
  _ => false,
};

Future<void> _constants() async {
  const keys = ['js_interop', 'js_util'];
  final values = [
    for (final (i, (source, _)) in _numbers.indexed) 'const v$i = $source;',
  ];
  final members = <String>[];
  for (var i = 0; i < _numbers.length; i++) {
    final flags = [
      for (var j = 0; j < _numbers.length; j++) 'identical(v$i, v$j)',
      for (final key in keys) "bool.fromEnvironment('dart.library.$key')",
    ];
    members.add('r$i([${flags.join(',')}])');
  }
  final path = writeSources({
    'main.dart':
        '''
${values.join('\n')}
enum Row {
  ${members.join(',\n')};
  const Row(this._name);
  final List<bool> _name;
}
void main() {}
''',
  }).path;
  final files = await packagedSdkFiles();
  for (final enabled in [null, ...keys]) {
    final sdk = sdkFor(
      .macosArm64,
      files,
      environment: {if (enabled != null) 'dart.library.$enabled': 'true'},
    );
    final program = await loadProgram('$path/main.dart', sdk: sdk);
    final rows = program.main.element.getEnum('Row')!.constants;
    expect(rows.length, _numbers.length);
    for (final (i, field) in rows.indexed) {
      final row = field.computeConstantValue()!;
      final flags = row.getField('_name')!.toListValue()!;
      expect(
        [for (final flag in flags) flag.toBoolValue()],
        [
          for (final (_, value) in _numbers) _same(_numbers[i].$2, value),
          for (final key in keys) enabled == key,
        ],
        reason: '${_numbers[i].$1}, declared: $enabled',
      );
      expect(row.getField('index')!.toIntValue(), i);
    }
  }
}

/// The same declarations are checked together so an unexpected diagnostic on
/// an accepted variant and a missing diagnostic on a rejected one both fail.
(List<String>, Set<int>) _generatedDiagnostics() {
  final lines = <String>[], refused = <int>{};
  void line(String text, {bool invalid = false}) {
    lines.add(text);
    if (invalid) refused.add(lines.length);
  }

  line("import 'dart:ffi';");
  line("import 'other.dart' as eager;");
  line("import 'other.dart' deferred as lazy;");
  line('extension type Id(int value) { int read() => value; }');
  line('extension Add<T> on List<T> { T operator +(T x) => x; }');
  for (var depth = 1; depth <= 3; depth++) {
    for (final nullable in [false, true]) {
      final bounds = [
        'T0 extends Id${nullable ? '?' : ''}',
        for (var i = 1; i < depth; i++) 'T$i extends T${i - 1}',
      ];
      line(
        'int read${depth}_$nullable<${bounds.join(',')}>(T${depth - 1} x) => x.read();',
        invalid: nullable,
      );
    }
  }
  line('final class S extends Struct {');
  line('@Uint8() external int field;');
  line('void addresses() { final copy = field;');
  for (final receiver in ['field', 'this.field', 'copy']) {
    var expression = receiver;
    for (var depth = 0; depth < 3; depth++) {
      line('leaf($expression.address);', invalid: receiver == 'copy');
      expression = '($expression)';
    }
  }
  line('}}');
  line('@Native<Void Function(Pointer<Uint8>)>(isLeaf: true)');
  line('external void leaf(Pointer<Uint8> p);');
  line('void main() {');
  for (final prefix in ['eager', 'lazy']) {
    for (final type in ['int', 'String?', 'List<int>']) {
      for (final name in ['Box', 'Alias', 'fun']) {
        line(
          'print($prefix.$name<$type>);',
          invalid: prefix == 'lazy' && name != 'fun',
        );
      }
    }
  }
  for (final (type, value) in [
    ('int', '1'),
    ('String', "'s'"),
    ('bool', 'true'),
  ]) {
    for (final explicit in ['', '<$type>']) {
      line('print(Add$explicit(<$type>[]) + $value);');
      line('print(Add$explicit(<$type>[]) + null);', invalid: true);
    }
  }
  line('}');
  return (lines, refused);
}

Future<void> _diagnostics() async {
  final (lines, refused) = _generatedDiagnostics();
  final directory = writeSources({
    'main.dart': lines.join('\n'),
    'other.dart':
        'class Box<T> {}\ntypedef Alias<T> = Box<T>;\nT fun<T>(T x) => x;',
  });
  final path = '${directory.path}/main.dart';
  await expectLater(
    loadProgram(path, sdk: await packagedSdk()),
    throwsA(
      isA<CompileFailure>().having(
        (error) => {for (final problem in error.problems) problem.line},
        'lines',
        refused,
      ),
    ),
  );
  final official = await Process.run('$hostSdk/bin/dart', [
    'compile',
    'kernel',
    path,
    '-o',
    '${directory.path}/test.dill',
  ]);
  expect(official.exitCode, isNot(0));
  final errors = '${official.stdout}\n${official.stderr}';
  final reported = RegExp(r'main\.dart:(\d+):\d+: Error:').allMatches(errors);
  expect(
    {for (final match in reported) int.parse(match[1]!)},
    refused,
    reason: errors,
  );
}

/// Freshening a binder and nesting its covariant receiver preserve the static
/// member return type, including the default of a dependent type parameter.
Future<void> _extensionOverrides() async {
  final declarations = ['Type typeOf<T>(T value) => T;'], calls = <String>[];
  var i = 0;
  for (final binder in ['T', 'Element']) {
    var representation = binder, value = '1';
    for (var depth = 1; depth <= 3; depth++) {
      representation = 'List<$representation>';
      value = '[$value]';
      final member = 'first${'.first' * (depth - 1)}';
      final name = 'E${i++}';
      declarations.add("""
extension $name<$binder, Tail extends List<$binder>> on $representation {
  $binder get head => $member;
  Type get tail => Tail;
  void check() {
    final receiver = this;
    print((typeOf($name(this).head), typeOf($name(receiver).head),
           typeOf($name<$binder, Tail>(this).head), $name(this).tail));
  }
}""");
      calls.add('$name<num, List<int>>($value).check();');
    }
  }
  await compareGenerated(
    "${declarations.join('\n')}\nvoid main() { ${calls.join('\n')} }",
  );
}

void main() {
  test('self-named overrides preserve binder identity', _extensionOverrides);
  test(
    'enum fields preserve native numeric identity and the declared target',
    _constants,
  );
  test(
    'type diagnostics survive changes of binder depth and expression shape',
    _diagnostics,
  );
}
