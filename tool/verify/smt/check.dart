import 'dart:io';

import '../support.dart';

/// Proves emitted A64 against the Dart it compiles, for all 64-bit inputs,
/// and that each proof rejects a mutated instruction.
///
/// Usage: `dart tool/verify/smt/check.dart <z3>`, after
/// `dart run test/support/compiler.dart` builds the fixtures.
void main(List<String> arguments) {
  if (arguments.length != 1) fail('Usage: check.dart <z3>');
  final z3 = arguments.single;
  final version = output([z3, '--version']);
  if (!version.startsWith('Z3 version 4.')) fail(version);
  final here = File.fromUri(Platform.script).parent.path;
  _expect(z3, File('$here/partition.smt2').readAsStringSync(), 'unsat\nunsat');
  stdout.writeln('ordered witness partition and homogeneous leaves proved');
  for (final mode in ['false', 'true']) {
    _wrappedAdd(z3, File('build/test/integer_steps/mir-$mode/integer_steps.o'));
  }
  _comparisonLeaf(z3, File('build/test/runtime_types/mir-true/exercise.o'));
}

/// Gives what z3 answers for [query], or fails unless it is [expected].
String _expect(String z3, String query, [String? expected]) {
  final work = Directory.systemTemp.createTempSync('dartc-smt-');
  try {
    final file = File('${work.path}/query.smt2')..writeAsStringSync(query);
    final answer = Process.runSync(z3, [file.path]).stdout.toString().trim();
    if (expected != null && answer != expected) {
      fail('Expected $expected, z3 answered:\n$answer\n$query');
    }
    return answer;
  } finally {
    work.deleteSync(recursive: true);
  }
}

const _zero = '(_ bv0 64)';

/// The value that the acyclic code of `step` returns for x0 and x1.
String _returned(Map<int, Instruction> code) {
  String walk(
    int pc,
    Map<String, String> registers,
    Map<String, String> flags,
    Set<int> seen,
  ) {
    if (!seen.add(pc)) fail('Loop outside the proof at $pc');
    final (word: _, :op, :operands) = code[pc]!;
    String next(int at, Map<String, String> values) =>
        walk(at, values, flags, {...seen});
    if (op == 'ret' && operands.single.isEmpty) return registers['x0']!;
    if (op == 'b') return next(int.parse(operands.single), registers);
    if (op.startsWith('b.')) {
      return '(ite ${flags[op.substring(2)]} '
          '${next(int.parse(operands.single), registers)} '
          '${next(pc + 4, registers)})';
    }
    final String value;
    switch ((op, operands)) {
      case ('adds', [_, final left, final right]):
        final (a, b) = (registers[left]!, registers[right]!);
        value = '(bvadd $a $b)';
        final negative = '(bvslt $value $_zero)';
        final overflow =
            '(and (= (bvslt $a $_zero) (bvslt $b $_zero)) '
            '(distinct (bvslt $a $_zero) $negative))';
        flags = {
          'mi': negative,
          'pl': '(not $negative)',
          'lt': '(distinct $negative $overflow)',
          'ge': '(= $negative $overflow)',
        };
      case ('csel', [_, final yes, final no, final condition]):
        value = '(ite ${flags[condition]} ${registers[yes]} ${registers[no]})';
      case ('mov', [_, final source]):
        value = registers[source]!;
      default:
        fail('Instruction outside the proof at $pc: $op $operands');
    }
    final destination = operands.first;
    if (!RegExp(r'^x(?:[12]?\d|30)$').hasMatch(destination)) {
      fail('Not a 64-bit register: $destination');
    }
    return next(pc + 4, {...registers, destination: value});
  }

  return walk(
    code.keys.reduce((a, b) => a < b ? a : b),
    {'x0': 'x', 'x1': 'y'},
    {},
    {},
  );
}

String _stepQuery(Map<int, Instruction> code, [String extra = '']) =>
    '''
(set-logic QF_BV)
(declare-const x (_ BitVec 64))
(declare-const y (_ BitVec 64))
$extra
(assert (distinct ${_returned(code)}
  (ite (bvslt (bvadd x y) $_zero) y (bvadd x y))))
(check-sat)
''';

/// Proves that `step` returns its Dart value, where the sum wraps at 64 bits
/// and a flag-setting add feeds the sign test, then that swapping MI and PL
/// for LT and GE gives a counterexample.
void _wrappedAdd(String z3, File object) {
  final code = disassemble(object, 'step');
  _expect(z3, _stepQuery(code), 'unsat');
  stdout.writeln('${object.path}: unsat (${code.length * 4} bytes)');
  final [MapEntry(key: pc, value: conditional)] = [
    for (final entry in code.entries)
      if (entry.value.op == 'csel' || entry.value.op.startsWith('b.')) entry,
  ];
  final shift = conditional.op == 'csel' ? 12 : 0;
  if (!{4, 5}.contains(conditional.word >> shift & 15)) {
    fail('Expected a sign condition at $pc: $conditional');
  }
  final work = Directory.systemTemp.createTempSync('dartc-smt-');
  try {
    final mutant = File('${work.path}/mutant.o')
      ..writeAsBytesSync(patched(object, pc, [conditional.word ^ 15 << shift]));
    final query = _stepQuery(
      disassemble(mutant, 'step'),
      '(assert (= y (_ bv1 64)))',
    );
    _expect(z3, query, 'sat');
    stdout.writeln('  LT/GE mutation: sat');
  } finally {
    work.deleteSync(recursive: true);
  }
}

const _compare = 0xeb01001f, _select = 0x9a9fa7e0, _return = 0xd65f03c0;

/// Gives the query whose model is a wrong answer of the signed comparison
/// leaf with [words], which is unsatisfiable when the leaf is correct.
String _leafQuery(List<int> words) {
  final [compare, select, ret] = words;
  if (compare & ~0x1f0000 != _compare & ~0x1f0000 ||
      compare >> 16 & 31 > 1 ||
      select & ~0xf000 != _select & ~0xf000 ||
      !{10, 11}.contains(select >> 12 & 15) ||
      ret != _return) {
    fail('Unexpected comparison leaf: $words');
  }
  final rhs = compare >> 16 & 31 == 0 ? 'a' : 'b';
  String sign(String n) => '((_ extract 63 63) $n)';
  final difference = '(bvsub a $rhs)';
  final overflow =
      '(and (distinct ${sign('a')} ${sign(rhs)}) '
      '(distinct ${sign(difference)} ${sign('a')}))';
  final less = '(xor (= ${sign(difference)} #b1) $overflow)';
  // CSINC x0, xzr, xzr, GE gives zero on GE and one otherwise.
  final bit = select >> 12 & 15 == 10 ? less : '(not $less)';
  return '''
(set-logic QF_BV)
(declare-const a (_ BitVec 64))
(declare-const b (_ BitVec 64))
(assert (distinct $bit (bvslt a b)))
(check-sat)
''';
}

/// Proves the leaf that selects by tag, compares the whole object with an
/// independently written one, and rejects two mutations.
void _comparisonLeaf(String z3, File object) {
  final text = textSection(object);
  if (text.size != 12) fail('Expected one 12-byte text section: $text');
  final code = disassemble(object, 'exercise');
  final words = [for (final instruction in code.values) instruction.word];
  _expect(z3, _leafQuery(words), 'unsat');
  final work = Directory.systemTemp.createTempSync('dartc-smt-');
  try {
    final control = File('${work.path}/control.o');
    output([
      Platform.resolvedExecutable,
      'pub/dartc_object/tool/runtime_type_control.dart',
      control.path,
    ]);
    if ('${control.readAsBytesSync()}' != '${object.readAsBytesSync()}') {
      fail('${object.path} differs from the control object.');
    }
  } finally {
    work.deleteSync(recursive: true);
  }
  for (final (label, variant) in [
    ('same input', [_compare ^ 1 << 16, _select, _return]),
    ('inverse condition', [_compare, _select ^ 1 << 12, _return]),
  ]) {
    _expect(z3, _leafQuery(variant), 'sat');
    stdout.writeln('$label mutation: sat');
  }
  stdout.writeln(
    'all 2^128 inputs; ${object.lengthSync()} object bytes equal the control',
  );
}
