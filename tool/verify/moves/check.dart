import 'dart:convert';
import 'dart:io';

import '../support.dart';

/// Checks the parallel assignment that the allocator emits on a loop edge
/// against the Lean model, reading the object as LLVM does.
///
/// Usage: `dart tool/verify/moves/check.dart <lean>`
void main(List<String> arguments) {
  if (arguments.length != 1) fail('Usage: check.dart <lean>');
  final lean = arguments.single;
  final version = output([lean, '--version']);
  if (!version.contains('version 4.34.1,')) fail(version);
  final here = File.fromUri(Platform.script).parent.path;
  final work = Directory(
    Directory.systemTemp
        .createTempSync('dartc-moves-')
        .resolveSymbolicLinksSync(),
  );
  try {
    _check(lean, here, work.path);
  } finally {
    work.deleteSync(recursive: true);
  }
}

/// A location written or read by a move: a register `xN` or a slot `sN`.
typedef _Move = (String, Object);

void _check(String lean, String here, String work) {
  output([
    Platform.resolvedExecutable,
    'pub/dartc_aarch64/tool/parallel_moves.dart',
    work,
  ]);
  final kernel = [lean, '-DwarningAsError=true'];
  output([
    ...kernel,
    '-o',
    '$work/ParallelMoves.olean',
    'ParallelMoves.lean',
  ], directory: here);
  final object = File('$work/moves.o');
  final plan = [
    for (final [destination, source]
        in jsonDecode(File('$work/plan.json').readAsStringSync()) as List)
      (destination as String, source as Object),
  ];
  final (pc, code) = _edge(object);
  final original = [for (final instruction in code) instruction.word];
  final image = object.readAsBytesSync();
  if ('${patched(object, pc, original)}' != '$image') {
    fail('The LLVM listing disagrees with the Mach-O text.');
  }
  File('$work/caller.c').writeAsStringSync('''
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
extern uint64_t rotate(uint64_t);
int main(void) {
  printf("%" PRIu64 "\\n%" PRIu64 "\\n", rotate(0), rotate(41));
}
''');
  final (untaken, taken) = (_expected(plan, 0), _expected(plan, 41));
  final lines = [
    'import ParallelMoves',
    'open ParallelMoves',
    'def plan : List Move := ${_lean(plan)}',
  ];
  for (final (i, (label, words)) in [
    ('emitted', original),
    ..._controls(code, plan),
  ].indexed) {
    object.writeAsBytesSync(patched(object, pc, words));
    final (_, decoded) = _edge(object);
    lines.add(
      'example : accepts plan ${_lean(_decode(decoded))} = '
      '${i == 0} := by decide',
    );
    output([
      'cc',
      '-Wall',
      '-Werror',
      '$work/caller.c',
      object.path,
      '-o',
      '$work/caller',
    ]);
    final [control, result] = [
      for (final line in LineSplitter.split(output(['$work/caller'])))
        BigInt.parse(line).toSigned(64).toInt(),
    ];
    if (control != untaken || (result == taken) != (i == 0)) {
      fail(
        '$label: expected $untaken, $taken on the original, got '
        '$control, $result',
      );
    }
    stdout.writeln('$label: untaken $control, taken $result');
    object.writeAsBytesSync(image);
  }
  File('$work/Check.lean').writeAsStringSync('${lines.join('\n')}\n');
  output(
    [...kernel, '$work/Check.lean'],
    directory: work,
    environment: {'LEAN_PATH': work},
  );
  stdout.writeln(
    'Lean checked ${plan.length} destinations, ${code.length * 4} emitted '
    'bytes and three negative controls',
  );
}

/// Where the loop edge of `rotate` starts and its instructions.
(int, List<Instruction>) _edge(File object) {
  final code = disassemble(object, 'rotate');
  int target(Instruction instruction) => int.parse(instruction.operands.last);
  final [(end, header)] = [
    for (final MapEntry(key: pc, value: instruction) in code.entries)
      if (instruction.op == 'b' && target(instruction) < pc)
        (pc, target(instruction)),
  ];
  final condition = code[header]!;
  if (condition.op != 'cbnz') {
    fail('Expected the loop condition at $header: $condition');
  }
  final begin = target(condition);
  return (begin, [for (var pc = begin; pc < end; pc += 4) code[pc]!]);
}

/// The assignments of [code], with a contiguous MOV-wide literal as one.
List<_Move> _decode(List<Instruction> code) {
  final moves = <_Move>[];
  for (var i = 0; i < code.length;) {
    final (:word, :op, :operands) = code[i++];
    switch (op) {
      case 'nop':
        continue;
      case 'mov' when operands[1].startsWith('#'):
        final destination = operands[0];
        var literal = _immediate(operands[1]);
        for (; i < code.length && code[i].op == 'movk'; i++) {
          final [register, immediate, shift] = code[i].operands;
          if (register != destination) {
            fail('Non-contiguous literal: ${code[i]}');
          }
          final bits = int.parse(shift.substring('lsl #'.length));
          literal =
              literal & ~(BigInt.from(0xffff) << bits) |
              _immediate(immediate) << bits;
        }
        moves.add((destination, literal));
      case 'mov':
        moves.add((operands[0], operands[1]));
      case 'ldr' || 'str':
        final access = RegExp(r'^(x\d+), \[sp(?:, #(0x[\da-f]+|\d+))?\]$')
            .firstMatch(operands.join(', '));
        final offset = int.parse(access?[2] ?? '0');
        if (access == null || offset % 8 != 0) {
          fail('Unsupported stack access: $op $operands');
        }
        final (register, slot) = (access[1]!, 's${offset ~/ 8}');
        moves.add(op == 'ldr' ? (register, slot) : (slot, register));
      default:
        fail('Unsupported move instruction: $op $operands ($word)');
    }
  }
  return moves;
}

BigInt _immediate(String text) =>
    BigInt.parse(text.substring(1)).toUnsigned(64);

String _lean(List<_Move> moves) {
  int location(String name) => switch (name[0]) {
    'x' when int.parse(name.substring(1)) <= 30 => int.parse(name.substring(1)),
    's' => 32 + int.parse(name.substring(1)),
    _ => fail('Unknown A64 location: $name'),
  };
  return '[${[for (final (destination, source) in moves) '⟨${location(destination)}, '
        '${source is String ? '.loc ${location(source)}' : '.lit ${_unsigned(source)}'}⟩'].join(',')}]';
}

BigInt _unsigned(Object literal) =>
    literal is BigInt ? literal : BigInt.from(literal as int).toUnsigned(64);

/// The emitted words with one restore or ordering mistake each.
Iterable<(String, List<int>)> _controls(
  List<Instruction> code,
  List<_Move> plan,
) sync* {
  final words = [for (final instruction in code) instruction.word];
  const nop = 0xd503201f;
  final register = code.indexWhere(
    (i) => i.op == 'mov' && i.operands.last == 'x16',
  );
  final slot = [
    for (var i = 1; i < code.length; i++)
      if (code[i].op == 'str' &&
          code[i].operands.first == 'x16' &&
          code[i].operands[1].startsWith('[sp') &&
          code[i - 1].op == 'str' &&
          code[i - 1].operands.first == 'x17')
        i,
  ].first;
  for (final (label, index) in [
    ('register swap', register),
    ('stack cycle', slot),
  ]) {
    yield (label, [...words]..[index] = nop);
  }
  final [destination] = [
    for (final (destination, source) in plan)
      if (source == 0 && destination.startsWith('x')) destination,
  ];
  final at = code.indexWhere(
    (i) =>
        i.op == 'mov' &&
        i.operands.first == destination &&
        i.operands[1].startsWith('#'),
  );
  yield (
    'early constant',
    [words[at], ...words.sublist(0, at), ...words.sublist(at + 1)],
  );
}

/// The checksum that `rotate` returns for [argument] after the assignment.
int _expected(List<_Move> plan, int argument) {
  var initial = <int>[argument, for (var i = 1; i < plan.length; i++) i];
  if (argument != 0) {
    final old = {
      for (final (i, (destination, _)) in plan.indexed) destination: initial[i],
    };
    initial = [
      for (final (_, source) in plan) source is int ? source : old[source]!,
    ];
  }
  return initial.fold(0, (result, value) => result * 2 + value);
}
