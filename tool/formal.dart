/// Checks `formal/` with the Lean `tool/setup.dart` pins: builds the proofs,
/// and checks what dartc's code writes with the checkers they prove.
///
/// Usage: `dart run tool/formal.dart`
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/ast/ast.dart' show CompilationUnit;
import 'package:analyzer/dart/element/element.dart'
    show TopLevelFunctionElement;
import 'package:dartc/compiler_api.dart' show Target;
import 'package:dartc_aarch64/arithmetic.dart';
import 'package:dartc_aarch64/assembler.dart';
import 'package:dartc_aarch64/control.dart';
import 'package:dartc_aarch64/dartc_aarch64.dart' as arm;
import 'package:dartc_driver/dartc_driver.dart'
    show
        HeapEntry,
        ManagedHeap,
        ObjectPlan,
        SsaCodeContract,
        SsaCommandFallback,
        SsaCommand,
        assembleProgram,
        lineCommand,
        linkNativeExecutable,
        linuxMainStackQuery,
        writeDecimalLine;
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/mir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart';
import 'package:dartc_ir/word_builder.dart';
import 'package:dartc_isa/allocation.dart';
import 'package:dartc_isa/dartc_isa.dart';
import 'package:dartc_isa/moves.dart';
import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_lowering/dartc_lowering.dart';
import 'package:dartc_object/dartc_object.dart';
import 'package:dartc_optimize/dartc_optimize.dart';
import 'package:dartc_runtime/dartc_runtime.dart';
import 'package:dartc_runtime/io_queue.dart';
import 'package:dartc_x86_64/dartc_x86_64.dart';

import 'heap_inputs.dart';
import 'setup.dart' as setup;

part 'formal_affine.dart';
part 'formal_pruning.dart';
part 'formal_allocation.dart';
part 'formal_arguments.dart';
part 'formal_parse.dart';
part 'formal_chains.dart';
part 'formal_collection.dart';
part 'formal_descriptors.dart';
part 'formal_destinations.dart';
part 'formal_byte_isa.dart';
part 'formal_bytes.dart';
part 'formal_counts.dart';
part 'formal_multiples.dart';
part 'formal_packed.dart';
part 'formal_control.dart';
part 'formal_folding.dart';
part 'formal_grants.dart';
part 'formal_initial.dart';
part 'formal_layers.dart';
part 'formal_heap.dart';
part 'formal_inputs.dart';
part 'formal_io.dart';
part 'formal_isa.dart';
part 'formal_iteration.dart';
part 'formal_initialization.dart';
part 'formal_leaf.dart';
part 'formal_lifetime.dart';
part 'formal_batches.dart';
part 'formal_lines.dart';
part 'formal_void.dart';
part 'formal_scopes.dart';
part 'formal_projection.dart';
part 'formal_linux.dart';
part 'formal_loops.dart';
part 'formal_differences.dart';
part 'formal_parallel.dart';
part 'formal_runs.dart';
part 'formal_regions.dart';
part 'formal_stack.dart';
part 'formal_returns.dart';
part 'formal_storage.dart';
part 'formal_sole_array.dart';
part 'formal_relocations.dart';
part 'formal_spans.dart';
part 'formal_threads.dart';
part 'formal_text.dart';
part 'formal_trace.dart';
part 'formal_updates.dart';
part 'formal_series.dart';
part 'formal_word_isa.dart';
part 'formal_x64.dart';

Future<void> main() async {
  final lean = Directory('formal/lean').absolute.path;
  final bin = await setup.lean();
  await _run(['$bin/lake', 'build'], lean);
  await _checkHeap(lean, bin);
  await _checkLinuxStack(lean, bin);
  await _checkThreads(lean, bin);
  await _checkParallel(lean, bin);
  await _checkIsa(lean, bin);
  await _checkX64(lean, bin);
  await _checkLeaves(lean, bin);
  await _checkIteration(lean, bin);
  final relocations = File('$lean/.lake/Relocations.lean')
    ..writeAsStringSync(_relocations());
  _rewrote(_relocated, 'TextSection.assemble');
  await _run(['$bin/lake', 'env', '$bin/lean', relocations.path], lean);
  stdout.writeln(
    'Lean accepts $_relocated ARM64 relocations and $_images ELF dependency lists.',
  );
  final io = File('$lean/.lake/IoQueue.lean')..writeAsStringSync(_ioQueues());
  await _run(['$bin/lake', 'env', '$bin/lean', io.path], lean);
  stdout.writeln('Lean accepts the four traces from the I/O queue.');
  final moves = File('$lean/.lake/Moves.lean')..writeAsStringSync(_moves());
  await _run(['$bin/lake', 'env', '$bin/lean', moves.path], lean);
  stdout.writeln('Lean accepts every sequence dartc writes for $_plans plans.');
  final placed = File('$lean/.lake/Placement.lean')
    ..writeAsStringSync(_placements());
  await _run(['$bin/lake', 'env', '$bin/lean', placed.path], lean);
  stdout.writeln(
    'Lean accepts what dartc places for $_programs programs, '
    'which keep $_frames instances in their frames.',
  );
  final arithmetic = File('$lean/.lake/Arithmetic.lean')
    ..writeAsStringSync(_arithmetic());
  await _run(['$bin/lake', 'env', '$bin/lean', arithmetic.path], lean);
  stdout.writeln(
    'Lean accepts the instructions dartc writes for $_constants constants.',
  );
  final sums = File('$lean/.lake/Accumulators.lean')
    ..writeAsStringSync(_accumulators());
  _rewrote(_summed, 'accumulateSums');
  await _run(['$bin/lake', 'env', '$bin/lean', sums.path], lean);
  stdout.writeln('Lean accepts the loops dartc writes for $_summed functions.');
  final made = File('$lean/.lake/Constructions.lean')
    ..writeAsStringSync(_constructions());
  _rewrote(_constructed, 'constructInLoops');
  await _run(['$bin/lake', 'env', '$bin/lean', made.path], lean);
  stdout.writeln(
    'Lean accepts the loops dartc writes for $_constructed functions that '
    'construct.',
  );
  final control = File('$lean/.lake/Control.lean')
    ..writeAsStringSync(_control());
  _rewrote(_controlled, 'FunctionEmitter');
  for (final MapEntry(:key, :value) in _ruleCounts.entries) {
    _rewrote(value, 'Breaking $key');
  }
  await _run(['$bin/lake', 'env', '$bin/lean', control.path], lean);
  stdout.writeln(
    'Lean accepts the code dartc emits for $_controlled functions, and '
    'rejects it with each rule broken: ${_ruleCounts.entries.map((e) => '${e.value} ${e.key}').join(', ')}.',
  );
  final regions = File('$lean/.lake/Regions.lean')
    ..writeAsStringSync(await _regions());
  _rewrote(_retaining, 'storedParameters');
  _rewrote(_stretches, 'regions');
  await _run(['$bin/lake', 'env', '$bin/lean', regions.path], lean);
  stdout.writeln(
    'Lean accepts the $_stretches regions dartc finds in $_regionPrograms '
    'programs, in which $_retaining functions retain nothing.',
  );
}

var _constants = 0;

/// A pass that found nothing in the generated functions leaves its checker
/// with nothing to decide.
void _rewrote(int count, String pass) {
  if (count == 0) throw StateError('$pass found nothing to check.');
}

/// A Lean file in which the proved checkers must accept the instruction that
/// adds each constant an immediate encodes, and the shifts that multiply and
/// divide by each power of two: the edges of each encoding, and constants
/// that a fixed seed chooses.
String _arithmetic() {
  final lines = ['import dartc.aarch64.arithmetic', 'open arithmetic'];
  final random = Random(3);
  final constants = {
    for (final edge in [
      0,
      1,
      4095,
      4096,
      4097,
      0xfff000,
      0xfff001,
      1 << 24,
    ]) ...[edge, -edge],
    -1 << 63,
    (1 << 63) - 1,
    for (var k = 0; k < 63; k++) ...[1 << k, -1 << k],
    for (var i = 0; i < 300; i++)
      switch (i % 3) {
        0 => random.nextInt(1 << 32) - (1 << 31),
        1 => (random.nextInt(4096) << 12) * (random.nextBool() ? 1 : -1),
        _ => random.nextInt(4096) * (random.nextBool() ? 1 : -1),
      },
  };
  for (final constant in constants) {
    _constants++;
    final d = random.nextInt(31), n = random.nextInt(31);
    final bits = '${BigInt.from(constant).toUnsigned(64)}';
    void check(String checker, int word) => lines.add(
      'example : $checker $word $d $n $bits = true := by decide +kernel',
    );
    if (addImmediateOf(constant) case final immediate?) {
      check('adds', addConstant(d, n, immediate));
    }
    if (exponentOf(constant) case final k?) {
      check('multiplies', shiftLeft(d, n, k));
      check('divides', shiftRight(d, n, k));
    }
  }
  return '${lines.join('\n')}\n';
}

var _plans = 0;

/// A Lean file in which the proved checker must accept the sequence that
/// [sequenceMoves] writes for each plan: every plan over three places, and
/// larger plans that a fixed seed chooses.
String _moves() {
  final lines = ['import dartc.aarch64.parallel_moves', 'open parallel_moves'];
  void check(List<Move> plan) {
    _plans++;
    lines.add(
      'example : accepts ${_lean(plan)} ${_lean(sequenceMoves(plan))} = true '
      ':= by decide +kernel',
    );
  }

  final places = [
    const Location.inRegister(0),
    const Location.inRegister(1),
    Location.inSlot(0),
  ];
  final sources = [...places, null];
  for (var choice = 0; choice < pow(sources.length, places.length); choice++) {
    check([
      for (final (i, to) in places.indexed)
        switch (sources[choice ~/ pow(sources.length, i) % sources.length]) {
          final from? => (from: from, bits: null, to: to),
          null => (from: null, bits: -1 - i, to: to),
        },
    ]);
  }
  final random = Random(1);
  final pool = [
    for (final register in [0, 1, 2, 3, 9, 10, 19, 20, 21])
      Location.inRegister(register),
    for (final register in [32, 33, 40, 48]) Location.inRegister(register),
    for (var slot = 0; slot < 6; slot++) Location.inSlot(slot),
  ];
  for (var i = 0; i < 200; i++) {
    final destinations = ([
      ...pool,
    ]..shuffle(random)).take(1 + random.nextInt(12));
    check([
      for (final to in destinations)
        random.nextInt(5) == 0
            ? (from: null, bits: random.nextInt(1 << 32) << 31, to: to)
            : (from: pool[random.nextInt(pool.length)], bits: null, to: to),
    ]);
  }
  return '${lines.join('\n')}\n';
}

/// [moves] as a Lean list, with registers as their numbers and the slots
/// after them.
String _lean(List<Move> moves) {
  String place(Location at) => '${at.isRegister ? at.register : 64 + at.slot}';
  return '[${[for (final (:from, :bits, :to) in moves) '⟨${place(to)}, ${from == null ? '.lit ${BigInt.from(bits!).toUnsigned(64)}' : '.loc ${place(from)}'}⟩'].join(', ')}]';
}

var _programs = 0, _frames = 0;

/// A Lean file in which the proved checker must accept what [placeInstances]
/// places for each program that a fixed seed generates.
String _placements() {
  final lines = ['import dartc.lowering.placement', 'open placement'];
  final random = Random(2), controls = <String>[];
  for (; _programs < 300; _programs++) {
    _graph(_program(random), lines, controls);
  }
  _rewrote(controls.length, 'placement controls');
  return '${[...lines, ...controls].join('\n')}\n';
}

/// Up to three functions that make instances, call one another and a
/// function outside the program, store, invoke, build records, return and
/// pass values between their blocks.
Map<Declaration, MirFunction> _program(Random random) {
  const outside = (library: 'formal', name: 'outside');
  final ids = [
    for (var f = 0; f < 1 + random.nextInt(3); f++)
      (library: 'formal', name: 'f$f'),
  ];
  final arity = {for (final id in ids) id: random.nextInt(3), outside: 2};
  MirFunction function(Declaration id) {
    var next = 0;
    final blocks = 1 + random.nextInt(3);
    final parameters = [
      for (var b = 0; b < blocks; b++)
        [
          for (var p = 0; p < (b == 0 ? arity[id]! : random.nextInt(3)); p++)
            ValueId(next++),
        ],
    ];
    return MirFunction(id, [
      for (var b = 0; b < blocks; b++)
        () {
          final values = [...parameters[b]];
          final definitions = <(ValueId, MirOp)>[];
          ValueId pick() => values[random.nextInt(values.length)];
          List<ValueId> some(int count) => [
            for (var i = 0; i < count; i++) pick(),
          ];
          void define(MirOp op) {
            final value = ValueId(next++);
            definitions.add((value, op));
            values.add(value);
          }

          define(IntLiteral(b));
          for (var d = random.nextInt(6); d > 0; d--) {
            final target = random.nextInt(4) == 0
                ? outside
                : ids[random.nextInt(ids.length)];
            define(switch (random.nextInt(5)) {
              0 || 1 => NewInstance(0, 1, storage: .unlessEscaping),
              2 => StaticCall(target, some(arity[target]!)),
              3 =>
                random.nextBool()
                    ? WriteField(pick(), 0, pick(), reference: true)
                    : Invoke(pick(), some(random.nextInt(3))),
              _ => ConstructRecord(some(1 + random.nextInt(2))),
            });
          }
          Edge edge() {
            final to = random.nextInt(blocks);
            return Edge(BlockId(to), some(parameters[to].length));
          }

          return BasicBlock(
            BlockId(b),
            parameters[b],
            definitions,
            switch (random.nextInt(3)) {
              0 => Return(pick()),
              1 => Jump(edge()),
              _ => Branch(pick(), edge(), edge()),
            },
          );
        }(),
    ]);
  }

  return {for (final id in ids) id: function(id)};
}

/// [program] as a Lean graph and the values its frame instances flow to,
/// which this tells from the MIR apart from [placeInstances]. A value
/// returned, stored, passed to an invocation or a record, or passed to a
/// function outside the program is a sink.
void _graph(
  Map<Declaration, MirFunction> program,
  List<String> lines,
  List<String> controls,
) {
  final result = placeInstances(program);
  final index = <Declaration, int>{};
  var start = 0;
  for (final f in program.values) {
    index[f.declaration] = start;
    start += f.valueLimit;
  }
  final frame = <int, bool>{}, flows = <(int, int)>[], sinks = <int>[];
  for (final MapEntry(key: id, value: body) in program.entries) {
    int at(ValueId value) => index[id]! + value.index;
    final chosen = result[id]!.indexDefinitions();
    final parameters = {for (final b in body.blocks) b.id: b.parameters};
    for (final block in body.blocks) {
      for (final (defined, op) in block.definitions) {
        switch (op) {
          case NewInstance(storage: .unlessEscaping):
            final placed = chosen[defined] as NewInstance;
            if (placed.classTag != op.classTag ||
                placed.fields != op.fields ||
                placed.storage == InstanceStorage.unlessEscaping) {
              throw StateError('Invalid placement at $id/$defined');
            }
            frame[at(defined)] = placed.storage == InstanceStorage.frame;
          case StaticCall(:final target, :final arguments):
            for (final (i, argument) in arguments.indexed) {
              if (program[target] case final callee?) {
                final parameter = callee.parameters[i].index;
                flows.add((at(argument), index[target]! + parameter));
              } else {
                sinks.add(at(argument));
              }
            }
          case WriteField(:final value) ||
              WriteCell(:final value) ||
              WriteBinding(:final value):
            sinks.add(at(value));
          case Invoke(:final arguments) ||
              ConstructRecord(fields: final arguments):
            sinks.addAll(arguments.map(at));
          default:
        }
      }
      if (block.end case Return(:final value)) sinks.add(at(value));
      for (final edge in block.end.edges) {
        for (final (i, argument) in edge.arguments.indexed) {
          flows.add((at(argument), at(parameters[edge.block]![i])));
        }
      }
    }
  }
  _placementPaths(lines, controls, frame, flows, sinks);
}

void _placementPaths(
  List<String> lines,
  List<String> controls,
  Map<int, bool> frame,
  List<(int, int)> flows,
  List<int> sinks,
) {
  // Walk forward from each allocation, independently of the pass that
  // walks back from sinks. Give Lean the edges of a path for every
  // candidate assigned to the heap, including direct returns.
  List<int>? path(int site) {
    final seen = {site: <int>[]}, pending = [site];
    while (pending.isNotEmpty) {
      final from = pending.removeLast();
      if (sinks.contains(from)) return seen[from];
      for (final (a, b) in flows) {
        if (a != from || seen.containsKey(b)) continue;
        seen[b] = [...seen[a]!, b];
        pending.add(b);
      }
    }
    return null;
  }

  void check([int? flip]) {
    final frames = <int>[], sites = <String>[];
    for (final MapEntry(:key, :value) in frame.entries) {
      if (value != (key == flip)) {
        frames.add(key);
        sites.add('($key, none)');
      } else {
        sites.add('($key, some ${path(key) ?? <int>[]})');
      }
    }
    final held = {...frames}, pending = [...frames];
    while (pending.isNotEmpty) {
      final from = pending.removeLast();
      for (final (a, b) in flows) {
        if (a == from && held.add(b)) pending.add(b);
      }
    }
    if (flip == null) _frames += frames.length;
    (flip == null ? lines : controls).add(
      'example : places ⟨$frames, $flows, $sinks⟩ ${[...held]} $sites '
      '= ${flip == null} := by decide +kernel',
    );
  }

  check();
  if (controls.isEmpty && frame.containsValue(true)) {
    final escapes = frame.keys.where(
      (v) => !frame[v]! && (path(v)?.isNotEmpty ?? false),
    );
    if (escapes.isNotEmpty) {
      check(escapes.first);
      check(frame.keys.firstWhere((v) => frame[v]!));
    }
  }
}

Future<void> _run(List<String> command, String directory) async {
  final result = await Process.run(
    command.first,
    command.sublist(1),
    workingDirectory: directory,
  );
  if (result.exitCode != 0) {
    throw StateError('$command:\n${result.stdout}${result.stderr}');
  }
}

/// Value numbers as a Lean list.
String _values(Iterable<ValueId> vs) =>
    '[${vs.map((v) => v.index).join(', ')}]';

MirFunction _edit(MirFunction f, Iterable<_MirDef> Function(_MirDef) change) =>
    f.withBlocks([
      for (final b in f.blocks)
        BasicBlock(b.id, b.parameters, b.definitions.expand(change), b.end),
    ]);

MirFunction _change(MirFunction f, MirOp from, MirOp? to) =>
    _edit(f, (d) => d.$2 == from ? [if (to != null) (d.$1, to)] : [d]);

/// [body] as a Lean list of blocks for the models in `formal/lean`, whose
/// blocks and transfers have one shape, with each operation as [op] writes it.
String _leanBlocks<O>(FunctionBody<O> body, String Function(O) op) {
  String edge(Edge e) => '${e.block.index} ${_values(e.arguments)}';
  String end(Transfer t) => switch (t) {
    Return(:final value) => '(.ret ${value.index})',
    Jump(edge: final e) => '(.jump ${edge(e)})',
    Branch(:final condition, :final yes, :final no) =>
      '(.branch ${condition.index} ${edge(yes)} ${edge(no)})',
  };
  return '[${[
    for (final b in body.blocks) '⟨${b.id.index}, ${_values(b.parameters)}, [${[for (final (v, o) in b.definitions) '(${v.index}, ${op(o)})'].join(', ')}], ${end(b.end)}⟩',
  ].join(', ')}]';
}

/// The arithmetic shared by the service traces below.
int _calculate(WordOp op, List<int> a) => switch (op) {
  RotateRightI64(:final bits) => a.single >>> bits | a.single << (64 - bits),
  ShiftLeftI64() => a.first << (a.last & 63),
  OrI64() => a.first | a.last,
  XorI64() => a.first ^ a.last,
  AndI64() => a.first & a.last,
  PopulationI64() => [
    for (var i = 0; i < 64; i++)
      if ((a.single >> i) & 1 != 0) i,
  ].length,
  CountZerosI64(trailing: true) =>
    a.single == 0 ? 64 : ((a.single & -a.single) - 1).bitLength,
  CountZerosI64() => a.single < 0 ? 0 : 64 - a.single.bitLength,
  ZeroExtendI32() => a.single.toUnsigned(32),
  SignExtendI32() => a.single.toSigned(32),
  AddI64() => a.first + a.last,
  SubI64() => a.first - a.last,
  MulI64() => a.first * a.last,
  UnsignedDivideI64() =>
    (BigInt.from(a.first).toUnsigned(64) ~/ BigInt.from(a.last).toUnsigned(64))
        .toSigned(64)
        .toInt(),
  EqualI64() => a.first == a.last ? 1 : 0,
  SignedLessI64() => a.first < a.last ? 1 : 0,
  UnsignedLessI64() => (a.first ^ (1 << 63)) < (a.last ^ (1 << 63)) ? 1 : 0,
  SelectI64() => a.first != 0 ? a[1] : a[2],
  SubProductI64() => a.first - a[1] * a[2],
  _ => throw StateError('Unexpected service operation $op'),
};
