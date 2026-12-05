import 'dart:math';
import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/heap.dart' show machine;
import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/src/emit/allocate.dart';
import 'package:dartc_compiler/src/emit/arm64/registers.dart';
import 'package:dartc_compiler/src/emit/selection.dart';
import 'package:dartc_compiler/src/emit/stack_maps.dart';
import 'package:dartc_compiler/src/emit/support.dart';
import 'package:dartc_compiler/src/heap/returns.dart';
import 'package:test/test.dart';

import '../heap/simulated.dart';
import '../lir/support.dart';
import 'random_lir.dart';
import 'support.dart';

final _pair = LirSignature([.ref, .ref], .ref);

/// A module whose function `f` is built by [build]; `g` takes and gives
/// references.
LirModule _module(
  List<LirType> parameters,
  LirValue? Function(LirBlock block, List<LirParameter> p) build,
) => LirModule(
  functions: [
    function('f', parameters, .ref, build),
    function('g', [.ref, .ref], .ref, (_, p) => p[1]),
  ],
);

/// How many references [map] tells of, on the stack and in registers.
int _roots(StackMap map) {
  var count = map.offsets.length;
  for (var bits = map.registers; bits != 0; bits >>= 1) {
    count += bits & 1;
  }
  return count;
}

Set<LirValue> _liveAfter(LirFunction function, LirCall call) =>
    livenessOf(function).liveAfter(call);

/// Checks that the runtime finds [maps], and nothing between them.
void _expectFound(List<StackMap> maps, {bool arm = false}) {
  final memory = SimulatedMachine(), data = encodeStackMaps(maps, arm: arm);
  machine = memory;
  final table = memory.mapMemory(data.length);
  final words = ByteData.sublistView(data);
  for (var at = 0; at < data.length; at += 4) {
    memory.store32(table + at, words.getUint32(at, .little));
  }
  final found = {for (final map in maps) map.returnOffset: map};
  final end = maps.lastOrNull?.returnOffset ?? 0;
  for (var at = -2; at < end + 9000; at++) {
    final record = findStackMap(table, at);
    final expected = found[at];
    if (expected == null) {
      if (record != 0) fail('$at has none');
      continue;
    }
    expect([
      for (var i = 0; i < slotCount(record); i++) slotOffset(record, i) * 8,
    ], expected.offsets);
    expect(
      (registerMask(record), savedMask(record)),
      (expected.registers, expected.saved),
    );
  }
}

void main() {
  test('exactly the values used after a call are alive across it', () {
    late LirCall first, second;
    late List<LirParameter> p;
    final made = function('f', [.ref, .ref, .i64], .ref, (block, parameters) {
      p = parameters;
      first = block.add(Call('g', _pair, [p[0], p[1]]));
      second = block.add(Call('g', _pair, [first, p[1]]));
      block.add(Store(.i64, second, p[2]));
      return p[0];
    });
    expect(_liveAfter(made, first), {p[0], p[1], p[2]});
    expect(_liveAfter(made, second), {p[0], p[2]});
  });

  test('a value of one branch is not alive in the other', () {
    final entry = LirBlock([.i64, .ref]);
    final left = LirBlock(), right = LirBlock(), more = LirBlock();
    final [condition, object] = entry.parameters;
    entry.end(Branch(condition, LirEdge(left), LirEdge(right)));
    final made = left.add(Call('g', _pair, [object, object]));
    left.end(Jump(LirEdge(more)));
    final other = right.add(Call('g', _pair, [object, object]));
    right.end(Return(other));
    final last = more.add(Call('g', _pair, [made, made]));
    more.end(Return(more.add(Call('g', _pair, [made, last]))));
    final function = LirFunction('f', LirSignature([.i64, .ref], .ref), [
      entry,
      left,
      right,
      more,
    ]);
    expect(_liveAfter(function, other), isEmpty);
    expect(_liveAfter(function, made), isEmpty);
    expect(_liveAfter(function, last), {made});
  });

  test('a loop keeps what its next round needs', () {
    final entry = LirBlock([.ref, .i64]), loop = LirBlock([.i64]);
    final exit = LirBlock();
    final [object, count] = entry.parameters;
    entry.end(Jump(LirEdge(loop, [count])));
    final call = loop.add(Call('g', _pair, [object, object]));
    final rest = loop.add(
      IntBinary(.sub, loop.parameters[0], loop.add(ConstInt(1))),
    );
    loop.end(Branch(rest, LirEdge(loop, [rest]), LirEdge(exit)));
    exit.end(Return(call));
    final function = LirFunction('f', LirSignature([.ref, .i64], .ref), [
      entry,
      loop,
      exit,
    ]);
    expect(_liveAfter(function, call), {object, loop.parameters[0]});
  });

  test('references alive across calls are where the collector finds them', () {
    var found = 0;
    for (var seed = 0; seed < 60; seed++) {
      for (final made in RandomLir(seed).functions()) {
        final liveness = livenessOf(made);
        final allocation = Allocation(liveness, arm64Registers.values);
        for (final block in made.blocks) {
          for (final call in callsOf(block)) {
            for (final value in liveness.liveAfter(call)) {
              expect(liveness.intervals[value]!.crossesCall, isTrue);
              if (value.type != .ref) continue;
              found++;
              final preserved = arm64Registers.values[RegisterBank.word]!;
              expect(
                allocation.locations[value],
                anyOf(
                  isA<OnStack>(),
                  isA<InRegister>().having(
                    (place) => preserved.preserved.contains(place.number),
                    'preserved',
                    isTrue,
                  ),
                ),
              );
            }
          }
        }
      }
    }
    expect(found, greaterThan(100));
  });

  test('disjoint roots reuse a word while float moves have their own', () {
    final block = LirBlock();
    LirValue acrossCall(LirType type) {
      final value = block.add(
        Call('make${type.name}', LirSignature([], type), []),
      );
      block.add(Call('tick', LirSignature([]), []));
      block.add(Call('use${type.name}', LirSignature([type]), [value]));
      return value;
    }

    final first = acrossCall(.ref), number = acrossCall(.f64);
    final second = acrossCall(.ref);
    block.end(Return());
    final body = LirFunction('f', LirSignature([]), [block]);
    final allocation = Allocation(livenessOf(body), const {
      .word: RegisterSet(volatile: [], preserved: []),
      .float: RegisterSet(volatile: [], preserved: []),
    });
    final slot = allocation.locations[first]!;
    expect(allocation.locations[second], slot);
    expect(allocation.locations[number], isNot(slot));
    expect(allocation.spillCount, 2);
  });

  test('what a handler needs is on the stack', () {
    var found = 0;
    for (var seed = 0; seed < 60; seed++) {
      for (final made in RandomLir(seed).functions()) {
        final allocation = Allocation(livenessOf(made), arm64Registers.values);
        for (final block in made.blocks) {
          if (block.terminator case Invoke(:final onThrow)) {
            for (final value in onThrow.arguments) {
              if (Selection.constantOf(value) != null) continue;
              found++;
              expect(allocation.locations[value], isA<OnStack>());
            }
          }
        }
      }
    }
    expect(found, greaterThan(50));
  });

  test('throw targets are encoded for the runtime', () {
    final bytes = encodeThrowTargets(const [
      ThrowTarget(100, 200),
      ThrowTarget(104, 60),
    ]);
    expect(bytes.buffer.asInt32List(), [2, 100, 200, 104, 60]);
  });

  test('targets follow the calls that return to them', () {
    final entry = LirBlock([.i64]), normal = LirBlock([.ref]);
    final handler = LirBlock([.ref, .ref]);
    entry.end(
      Invoke(Alloc(entry.parameters[0]), LirEdge(normal), LirEdge(handler)),
    );
    normal.end(Return());
    handler.end(Return());
    final code = emitCode(
      LirModule(
        functions: [
          function(allocateSymbol, [.i64], .i64, (block, _) {
            return block.add(ConstInt(0));
          }),
          LirFunction('f', LirSignature([.i64]), [entry, normal, handler]),
        ],
      ),
    );
    final ThrowTarget(:returnOffset, :target) = code.throwTargets.single;
    expect(code.stackMaps.single.returnOffset, returnOffset);
    expect(target, greaterThan(returnOffset));
    expect(code.data, isEmpty);
  });

  test('only static objects that can reach writable storage need roots', () {
    final noArgs = LirSignature([]);
    final fixed = function('fixed', [], .ref, (block, _) {
      final value = block.add(StaticObject('immutable'));
      block.add(Call('callee', noArgs, []));
      return value;
    });
    final shared = function('shared', [], .ref, (block, _) {
      final value = block.add(StaticObject('alias'));
      block.add(Call('callee', noArgs, []));
      return value;
    });
    final module = LirModule(
      functions: [fixed, shared, function('callee', [], null, (_, _) => null)],
      statics: [
        LirStatic('immutable', List.filled(8, 0)),
        LirStatic('alias', List.filled(8, 0), references: {0: 'mutable'}),
        LirStatic('mutable', List.filled(8, 0), writable: true),
      ],
    );
    final [a, b] = emitCode(module).stackMaps;
    expect(_roots(a), 0);
    expect(_roots(b), 1);
  });

  test('an edge keeps a phi rooted if any input may refer to the heap', () {
    final signature = LirSignature([]);
    final result = LirSignature([.i64, .ref], .ref);
    LirFunction merge(String name, {required bool mayPointToHeap}) {
      final entry = LirBlock(result.parameters);
      final tagged = LirBlock(), empty = LirBlock(), join = LirBlock([.ref]);
      entry.end(
        Branch(entry.parameters.first, LirEdge(tagged), LirEdge(empty)),
      );
      final bits = tagged.add(ConstInt(3));
      final value = tagged.add(Convert(.intToRef, bits));
      tagged.end(Jump(LirEdge(join, [value])));
      empty.end(
        Jump(
          LirEdge(join, [
            mayPointToHeap ? entry.parameters.last : empty.add(ConstNull()),
          ]),
        ),
      );
      join
        ..add(Call('callee', signature, []))
        ..end(Return(join.parameters.single));
      return LirFunction(name, result, [entry, tagged, empty, join]);
    }

    final module = LirModule(
      functions: [
        merge('constant', mayPointToHeap: false),
        merge('mixed', mayPointToHeap: true),
        function('callee', [], null, (_, _) => null),
      ],
    );
    final [constant, mixed] = emitCode(module).stackMaps;
    expect(_roots(constant), 0);
    expect(_roots(mixed), 1);
  });

  test('each call lists where its live references are', () {
    final module = _module([.ref, .ref, .i64], (block, p) {
      final first = block.add(Call('g', _pair, [p[0], p[1]]));
      final second = block.add(Call('g', _pair, [first, p[1]]));
      block.add(Store(.i64, second, p[2]));
      return p[0];
    });
    final maps = emitCode(module).stackMaps;
    expect(maps, hasLength(2));
    final [first, second] = maps;
    expect(first.returnOffset, lessThan(second.returnOffset));
    // Below the frame, in distinct words.
    for (final map in maps) {
      expect(
        map.offsets,
        everyElement(allOf(isNegative, (int o) => o % 8 == 0)),
      );
      expect(map.offsets.toSet(), hasLength(map.offsets.length));
    }
    expect(_roots(first), 2);
    expect(_roots(second), 1);
    expect(first.offsets, containsAll(second.offsets));
    expect(second.registers & ~first.registers, 0);
  });

  test('folding preserves which references cross each call', () {
    final signature = LirSignature([]);
    for (var mask = 0; mask < 8; mask++) {
      final body = function('f', [.ref, .ref, .ref], null, (block, refs) {
        for (final afterCall in [false, true]) {
          for (final (i, ref) in refs.indexed) {
            if ((mask & (1 << i) != 0) == afterCall) {
              block.add(Convert(.refToInt, ref));
            }
          }
          block.add(Call('g', signature, []));
        }
        return null;
      });
      final folded = foldFunction(body, {});
      final calls = folded.entry.instructions.whereType<Call>().toList();
      final refs = folded.entry.parameters;
      expect(_liveAfter(folded, calls.first), {
        for (final (i, ref) in refs.indexed)
          if (mask & (1 << i) != 0) ref,
      });
      expect(_liveAfter(folded, calls.last), isEmpty);
    }
  });

  test('return addresses are those of the calls', () {
    final code = emitCode(
      _module([.ref], (block, p) {
        final address = block.add(SymbolAddress('g'));
        final first = block.add(Call('g', _pair, [p[0], p[0]]));
        return block.add(CallIndirect(address, _pair, [first, p[0]]));
      }),
    );
    final words = ByteData.sublistView(code.text);
    final found = [
      for (final map in code.stackMaps)
        words.getUint32(map.returnOffset - 4, .little),
    ];
    expect(found, [0x94000000, 0xd63f0100]);
  });

  test('allocation is a call too', () {
    final module = LirModule(
      functions: [
        function('f', [.ref], .ref, (block, p) {
          block.add(Alloc(block.add(ConstInt(16))));
          return p[0];
        }),
        function('.allocate', [.i64], .i64, (block, _) {
          return block.add(ConstInt(0));
        }),
      ],
    );
    expect(_roots(emitCode(module).stackMaps.single), 1);
  });

  test('allocation needs its function', () {
    final module = _module([], (block, _) {
      return block.add(Alloc(block.add(ConstInt(16))));
    });
    expect(
      () => emitCode(module),
      throwsA(
        isA<EmitUnsupported>().having(
          (e) => '$e',
          'text',
          contains('.allocate'),
        ),
      ),
    );
  });

  test('the encoded table can be searched', () {
    final maps = [
      StackMap(8, []),
      StackMap(24, [-16, -40]),
      StackMap(100, []),
      StackMap(104, [-16, -40]),
    ];
    // Three header words, seven index bytes padded to eight, the empty record
    // of two words, and one of masks and roots.
    expect(encodeStackMaps(maps), hasLength(12 + 8 + 8 + 8));
    expect(encodeStackMaps([]), hasLength(8));
    _expectFound(maps);
    _expectFound([]);
  });

  test('ARM64 returns are found at page and delta boundaries', () {
    _expectFound([
      StackMap(0, []),
      StackMap(252, [-8, -40]),
      StackMap(508, [-2040, -16]),
      StackMap(512, [-2048]),
      StackMap(764, []),
      StackMap(1024, [-262152, 8]),
    ], arm: true);
  });

  test('random tables can be searched', () {
    final random = Random(4);
    for (var round = 0; round < 60; round++) {
      var at = random.nextInt(9000);
      _expectFound([
        for (var i = random.nextInt(120); i > 0; i--)
          StackMap(
            at += 1 + random.nextInt(round < 30 ? 12 : 9000),
            [
              for (var j = random.nextInt(8); j > 0; j--)
                (random.nextInt(70000) - 35000) *
                    (random.nextInt(9) == 0 ? 80 : 8),
            ],
            registers: random.nextInt(4) == 0 ? random.nextInt(512) : 0,
            saved: random.nextInt(2) == 0 ? random.nextInt(512) : 0,
          ),
      ]);
    }
  });

  test('wide indexes still name the same roots on either side of a page', () {
    final many = [for (var i = 0; i < 0x7fff; i++) i * 8];
    _expectFound([
      for (var i = 0; i < 5; i++) StackMap(251 + i, [-8 * i, ...many.skip(1)]),
      StackMap(256, []),
      StackMap(257, [-32, ...many.skip(1)]),
    ]);
  });

  test('too many values in a record are refused', () {
    StackMap map(int count) =>
        StackMap(4, [for (var i = 0; i < count; i++) i * 8]);
    _expectFound([map(0x7fff)]);
    expect(
      () => encodeStackMaps([map(0x8000)]),
      throwsA(isA<EmitUnsupported>()),
    );
  });

  test('the runtime can find both tables', () {
    final code = emitCode(
      LirModule(
        functions: [
          function('f', [], null, (block, _) {
            block
              ..add(SymbolAddress(stackMapSymbol))
              ..add(SymbolAddress(textSymbol));
            return null;
          }),
        ],
      ),
    );
    expect(code.functions[textSymbol], 0);
    expect(
      code.data[stackMapSymbol],
      encodeStackMaps(code.stackMaps, arm: true, preserved: 9),
    );
    // Programs without a collector do not carry them.
    expect(emitCode(_module([.ref], (_, p) => p[0])).data, isEmpty);
  });
}
