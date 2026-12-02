import 'package:dartc_compiler/lir.dart';

import 'allocate.dart';
import 'liveness.dart';
import 'machine.dart';

/// A single entry into the region that requires a stack frame.
final class FrameRegion(
  final LirBlock entry,
  final Set<LirBlock> bare,
  final Map<Location, Location> temporary,
) {
  /// A call-free path may return before it needs a frame. Every other path
  /// must enter the frame once at the same block and stay inside it.
  static FrameRegion? of(
    LirFunction function,
    Liveness liveness,
    Allocation allocation,
    MachineRegisters registers,
  ) {
    if (function.blocks.length < 2 ||
        function.isEntered ||
        registers.stackWords(function.signature) != 0 ||
        _needs(function.entry)) {
      return null;
    }
    final bare = <LirBlock>{}, pending = [function.entry];
    LirBlock? gate;
    var returns = false;
    while (pending.isNotEmpty) {
      final block = pending.removeLast();
      if (block == gate || bare.contains(block)) continue;
      if (_needs(block)) {
        if (gate != null) return null;
        gate = block;
      } else {
        bare.add(block);
        final end = block.terminator!;
        if (end is Return) returns = true;
        for (final edge in end.edges) {
          pending.add(edge.target);
        }
      }
    }
    if (gate == null || !returns) return null;
    for (final block in liveness.order) {
      if (bare.contains(block)) continue;
      for (final edge in block.terminator!.edges) {
        if (edge.target == gate || bare.contains(edge.target)) return null;
      }
    }
    // All values used before the frame must fit caller-saved registers.
    final used = <InRegister>{};
    bool take(LirValue value) {
      final location = allocation.locations[value];
      if (location is InRegister) used.add(location);
      return location is! OnStack;
    }

    if (!gate.parameters.every(take)) return null;
    for (final block in bare) {
      if (!block.parameters.every(take)) return null;
      for (final instruction in block.instructions) {
        if (!take(instruction) || !instruction.inputs.every(take)) return null;
      }
      final end = block.terminator!;
      if (!end.inputs.every(take)) return null;
      for (final edge in end.edges) {
        if (!edge.arguments.every(take)) return null;
      }
    }
    final aliases = _registers(function, allocation, registers, used);
    return aliases == null ? null : FrameRegion(gate, bare, aliases);
  }

  static Map<Location, Location>? _registers(
    LirFunction function,
    Allocation allocation,
    MachineRegisters registers,
    Set<InRegister> used,
  ) {
    final map = <Location, Location>{}, taken = <Location>{};
    // Prefer the entry registers, then keep other assignments where they fit.
    final incoming = registers.argumentLocations(function.signature, .incoming);
    for (final (index, parameter) in function.entry.parameters.indexed) {
      final location = allocation.locations[parameter],
          argument = incoming[index];
      if (location is InRegister &&
          argument is InRegister &&
          !map.containsKey(location)) {
        map[location] = argument;
        taken.add(argument);
      }
    }
    for (final real in used) {
      if (map.containsKey(real)) continue;
      final free = registers.values[real.bank]!.volatile;
      if (free.contains(real.number) && taken.add(real)) {
        map[real] = real;
      }
    }
    for (final real in used) {
      if (map.containsKey(real)) continue;
      for (final number in registers.values[real.bank]!.volatile) {
        final to = InRegister(real.bank, number);
        if (taken.add(to)) {
          map[real] = to;
          break;
        }
      }
      if (!map.containsKey(real)) return null;
    }
    return map;
  }

  static bool _needs(LirBlock block) =>
      block.terminator is Invoke ||
      block.terminator is Throw ||
      block.instructions.any(
        (instruction) =>
            instruction is LirCall ||
            instruction is FrameAddress ||
            instruction is Resume,
      );
}
