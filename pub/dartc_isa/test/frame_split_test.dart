import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_object/dartc_object.dart' show Fragment;
import 'package:test/test.dart';

import 'support/bank.dart';

const v = ValueId.new, b = BlockId.new;
const _other = Declaration(library: 'test', name: 'other');
const _another = Declaration(library: 'test', name: 'another');

/// The parts that code is written for, each by its name.
Map<String, LirFunction> _partsOf(List<BasicBlock<WordOp>> blocks) {
  final parts = <String, LirFunction>{};
  emitSplit(
    LirFunction(const Declaration(library: 'test', name: 'f'), blocks),
    bank,
    'f',
    (id) => id.name,
    (function, symbol, symbolOf, last) {
      parts[symbol] = function;
      return Fragment(symbol, Uint8List(4), const []);
    },
  );
  return parts;
}

int _returns(LirFunction f) => f.blocks.where((b) => b.end is Return).length;

void main() {
  group('the last calls', _lastCalls);
  group('the last calls of a value', _lastCallsOfValues);
  group('the part with a frame', _framedParts);
}

void _lastCalls() {
  test('are those whose results are all that is returned', () {
    // Work between the call and the return needs a frame.
    for (final added in [false, true]) {
      final parts = _partsOf([
        BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
        BasicBlock(b(1), [], [
          (v(1), CallDirect(_other, [v(0)])),
        ], Jump(Edge(b(3), [v(1)]))),
        BasicBlock(b(2), [], [
          (v(2), CallDirect(_another, [v(0)])),
          if (added) (v(3), AddI64(v(2), v(0))),
        ], Jump(Edge(b(3), [added ? v(3) : v(2)]))),
        BasicBlock(b(3), [v(4)], [], Jump(Edge(b(4), [v(4)]))),
        BasicBlock(b(4), [v(5)], [], Return(v(5))),
      ]);
      expect(parts.keys, added ? ['f', 'f.rest'] : ['f']);
      expect(_returns(parts['f']!), 2);
    }
  });

  test('do not include one whose value is returned after more work', () {
    final parts = _partsOf([
      BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
      BasicBlock(b(1), [], [], Return(v(0))),
      BasicBlock(b(2), [], [
        (v(1), CallDirect(_other, [v(0)])),
        (v(2), StoreWord(v(1), v(0), .word)),
      ], Return(v(1))),
    ]);
    expect(parts.keys, ['f', 'f.rest']);
    expect(_returns(parts['f.rest']!), 1);
  });

  test('do not include one that gives only the first of the results', () {
    final pair = _partsOf([
      BasicBlock(
        b(0),
        [v(0)],
        [
          (v(1), CallDirect(_other, [v(0)])),
        ],
        Jump(Edge(b(1), [v(1)])),
      ),
      BasicBlock(b(1), [v(2)], [], Return(v(2), [v(0)])),
    ]);
    expect(pair['f']!.blocks, hasLength(2));
  });
}

void _lastCallsOfValues() {
  test('need no frame either', () {
    final parts = _partsOf([
      BasicBlock(b(0), [v(0), v(1)], [], Branch(v(1), Edge(b(1)), Edge(b(2)))),
      BasicBlock(b(1), [], [
        (v(2), CallAddress(v(0), [v(1)], abi: const CallSignature())),
      ], Jump(Edge(b(3), [v(2)]))),
      BasicBlock(b(2), [], [
        (v(3), CallDirect(_another, [v(1)])),
      ], Jump(Edge(b(3), [v(3)]))),
      BasicBlock(b(3), [v(4)], [], Return(v(4))),
    ]);
    expect(parts.keys, ['f']);
    expect(_returns(parts['f']!), 2);
    expect(RegisterAllocation(parts['f']!, bank).needsFrame, isFalse);
  });

  test('need one if C takes words from it or a function is between', () {
    CallAddress call({bool variadic = false, Declaration? through}) =>
        CallAddress(
          v(0),
          [v(1)],
          abi: const CallSignature(),
          variadic: variadic,
          through: through,
        );
    for (final (op, inFrame, isLast) in [
      (call(), false, true),
      (call(), true, false),
      (call(variadic: true), false, false),
      (call(through: _other), false, false),
    ]) {
      final allocation = RegisterAllocation(
        LirFunction(const Declaration(library: 'test', name: 'f'), [
          BasicBlock(
            b(0),
            [v(0), v(1)],
            [
              if (inFrame) ...[
                (v(3), StackArguments(outgoing: 16)),
                (v(4), StoreWord(v(3), v(1), .word)),
              ],
              (v(2), op),
            ],
            Return(v(2)),
          ),
        ]),
        bank,
      );
      expect(allocation.tailCalls, isLast ? {v(2)} : isEmpty);
    }
  });
}

void _framedParts() {
  test('is the only one that returns after its calls', () {
    // Two calls in one block need a frame. The way around them needs none,
    // whether it returns itself or its callee does.
    final parts = _partsOf([
      BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
      BasicBlock(b(1), [], [
        (v(1), CallDirect(_other, [v(0)])),
      ], Jump(Edge(b(3), [v(1)]))),
      BasicBlock(b(2), [], [
        (v(2), CallDirect(_another, [v(0)])),
        (v(3), CallDirect(_another, [v(2)])),
      ], Jump(Edge(b(3), [v(3)]))),
      BasicBlock(b(3), [v(4)], [], Return(v(4))),
    ]);
    expect(parts.keys, ['f', 'f.rest']);
    final MapEntry(value: first) = parts.entries.first;
    expect(RegisterAllocation(first, bank).needsFrame, isFalse);
    expect(RegisterAllocation(parts['f.rest']!, bank).needsFrame, isTrue);
  });

  test('enters a loop with new names', () {
    // The call after the loop returns by itself in one form of the function,
    // which has fewer blocks and values than the one that is split off.
    final parts = _partsOf([
      BasicBlock(
        b(0),
        [v(0)],
        [],
        Branch(v(0), Edge(b(1)), Edge(b(2), [v(0)])),
      ),
      BasicBlock(b(1), [], [], Return(v(0))),
      BasicBlock(
        b(2),
        [v(1)],
        [
          (v(2), CallDirect(_other, [v(1)])),
          (v(3), CallDirect(_other, [v(2)])),
        ],
        Branch(v(3), Edge(b(2), [v(3)]), Edge(b(3))),
      ),
      BasicBlock(b(3), [], [
        (v(4), CallDirect(_another, [v(0)])),
      ], Jump(Edge(b(4), [v(4)]))),
      BasicBlock(b(4), [v(5)], [], Return(v(5))),
    ]);
    final rest = parts['f.rest']!.blocks;
    expect({for (final b in rest) b.id}, hasLength(rest.length));
    final values = [
      for (final b in rest) ...[
        ...b.parameters,
        for (final (id, _) in b.definitions) id,
      ],
    ];
    expect(values.toSet(), hasLength(values.length));
  });

  test('has no block that nothing leads to', () {
    // The call at its start is the last thing in the other form of the
    // function, and the block that returns is not in that.
    final parts = _partsOf([
      BasicBlock(b(0), [v(0)], [], Branch(v(0), Edge(b(1)), Edge(b(2)))),
      BasicBlock(b(1), [], [], Return(v(0))),
      BasicBlock(b(2), [], [
        (v(1), FrameAddress()),
        (v(2), CallDirect(_other, [v(1)])),
      ], Jump(Edge(b(3), [v(2)]))),
      BasicBlock(b(3), [v(3)], [], Return(v(3))),
    ]);
    final rest = parts['f.rest']!;
    expect(rest.blocks.map((b) => b.id), [b(2), b(3)]);
    expect(rest.blocks.every((b) => rest.dominators.reaches(b.id)), isTrue);
  });
}
