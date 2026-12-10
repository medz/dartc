/// Checks `formal/` with the Lean `tool/setup.dart` pins: builds the proofs,
/// and checks what dartc's code writes with the checkers they prove.
///
/// Usage: `dart run tool/formal.dart`
library;

import 'dart:io';
import 'dart:math';

import 'package:dartc_aarch64/moves.dart';

import 'setup.dart' as setup;

Future<void> main() async {
  final lean = Directory('formal/lean').absolute.path;
  final bin = await setup.lean();
  await _run(['$bin/lake', 'build'], lean);
  final moves = File('$lean/.lake/Moves.lean')..writeAsStringSync(_moves());
  await _run(['$bin/lake', 'env', '$bin/lean', moves.path], lean);
  stdout.writeln('Lean accepts every sequence dartc writes for $_plans plans.');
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
