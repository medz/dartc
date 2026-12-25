/// Lowers bench/gate/limits.json to what main was measured to have.
///
/// CI runs this once a day, and only on main, so no change of anyone else
/// touches the file and none conflicts over it. It needs no packages.
library;

import 'dart:convert';
import 'dart:io';

import 'gate_rules.dart';

/// The most bytes that each file the gate measures may have.
const limitsFile = 'bench/gate/limits.json';

void main(List<String> arguments) {
  if (arguments.length != 1) {
    stderr.writeln(
      'Usage: dart tool/gate_limits.dart <what tool/gate.dart --out wrote>',
    );
    exit(64);
  }
  final measured = jsonDecode(File(arguments.single).readAsStringSync());
  final file = File(limitsFile);
  final limits = Limits.of(jsonDecode(file.readAsStringSync()));
  final next = limits.after(measured as Map<String, Object?>);
  const encoder = JsonEncoder.withIndent('  ');
  file.writeAsStringSync('${encoder.convert(next)}\n');
}
