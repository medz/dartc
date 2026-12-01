@TestOn('mac-os')
@Tags(['native'])
@Timeout.factor(6)
library;

import 'dart:math';

import 'package:test/test.dart';

import '../support/programs.dart';

typedef _Program = (String, List<String>);

_Program _guardedLengths() {
  final random = Random(25);
  const alphabet = ['a', 'é', '😀'];
  final strings = [
    '',
    '😀',
    for (var count = 1; count <= 8; count++)
      List.generate(
        count,
        (_) => alphabet[random.nextInt(alphabet.length)],
      ).join(),
  ];
  final cases = [
    for (final s in strings) ("'$s'", s.length),
    for (final other in ['null', 'true', '0', '-7', '2.5', 'const Object()'])
      (other, -1),
  ]..shuffle(random);
  return (
    '''
int length(Object? value) {
  if (value is! String) return -1;
  return value.length;
}
void main() {
  ${[for (final (literal, _) in cases) 'print(length($literal));'].join('\n')}
}
''',
    [for (final (_, expected) in cases) '$expected'],
  );
}

_Program _disjointPatterns() {
  final values = {
    'double': ['-0.0', '1.0', '1.5'],
    'int': ['-3', '0', '7'],
    'bool': ['true', 'false'],
  };
  final functions = StringBuffer(), calls = StringBuffer();
  for (final MapEntry(:key, :value) in values.entries) {
    functions.writeln('String match$key($key x) => switch (x) {');
    for (final other in values.keys.where((other) => other != key)) {
      functions.writeln("  $other() => 'wrong arm',");
    }
    functions.writeln(r"  _ => '$x', };");
    for (final literal in value) {
      calls.writeln('print(match$key($literal));');
    }
  }
  return (
    '$functions\nvoid main() { $calls }',
    [for (final literals in values.values) ...literals],
  );
}

_Program _emptyElementStreams() {
  final functions = StringBuffer(), calls = StringBuffer();
  final output = <String>[];
  for (final (name, type) in [('bottom', 'Never'), ('wide', 'Object?')]) {
    functions.writeln('''
Future<void> $name(Stream<$type> stream) async {
  try {
    await for (final value in stream) { print('body'); }
    print('done');
  } catch (error) { print('error \$error'); }
}
''');
    for (var steps = 0; steps <= 3; steps++) {
      for (final fails in [false, true]) {
        calls.writeln('await $name(events($steps, $fails));');
        output.addAll([
          for (var i = 0; i < steps; i++) 'producer $i',
          fails ? 'error $steps' : 'done',
        ]);
      }
    }
  }
  return (
    '''
Stream<Never> events(int steps, bool fails) async* {
  for (var i = 0; i < steps; i++) { await null; print('producer \$i'); }
  if (fails) throw steps;
}
$functions
void main() async { $calls }
''',
    output,
  );
}

void main() {
  for (final (name, generate) in [
    ('constant guards take the length of exactly the strings', _guardedLengths),
    (
      'disjoint primitive patterns preserve the matched value',
      _disjointPatterns,
    ),
    (
      'widening a stream of Never preserves its producer trace',
      _emptyElementStreams,
    ),
  ]) {
    test(name, () async {
      final (source, output) = generate();
      await checkGenerated(source, output);
    });
  }
}
