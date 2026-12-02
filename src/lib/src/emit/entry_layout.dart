import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'machine.dart';
import 'stack_maps.dart';

/// An alternate executable entry layout used when the compiler builds itself.
/// Ordinary native programs instantiate no such layout.
abstract interface class EntryLayout() {
  LirModule module(Target target);
  bool contains(String function);
  void emitGateway(
    Machine machine,
    List<StackMap> maps,
    Map<String, int> symbols,
  );
  Uint8List appendEntries(
    Uint8List native,
    Map<String, int> symbols,
    Target target,
  );
}
