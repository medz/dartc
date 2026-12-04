import 'package:dartc_compiler/lir.dart';

import 'allocate.dart';
import 'machine.dart';

/// The registers where calls, returns and the entry of [function] want or
/// leave each value, so that it can be there already.
Map<LirValue, List<int>> conventionalRegisters(
  LirFunction function,
  MachineRegisters registers,
) {
  final wanted = <LirValue, List<int>>{};
  void want(LirValue value, Location location) {
    if (location case InRegister(:final number)) {
      (wanted[value] ??= []).add(number);
    }
  }

  void meet(LirCall call, LirValue? result) {
    final locations = registers.argumentLocations(call.signature, .outgoing);
    final arguments = switch (call) {
      Call(:final arguments) || CallIndirect(:final arguments) => arguments,
      Alloc(:final size) => [size],
    };
    for (final (i, argument) in arguments.indexed) {
      want(argument, locations[i]);
    }
    if (result != null) want(result, registers.resultLocation(result.type!));
  }

  final incoming = registers.argumentLocations(function.signature, .incoming);
  for (final (i, parameter) in function.entry.parameters.indexed) {
    want(parameter, incoming[i]);
  }
  for (final block in function.blocks) {
    for (final instruction in block.instructions) {
      if (instruction is LirCall) {
        meet(instruction, instruction.type == null ? null : instruction);
      }
    }
    switch (block.terminator!) {
      case Return(value: final value?):
        want(value, registers.resultLocation(value.type!));
      case Invoke(:final call, :final onReturn):
        final result = call.type == null ? null : onReturn.target.parameters[0];
        meet(call, result);
      default:
        break;
    }
  }
  return wanted;
}
