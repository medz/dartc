import 'package:dartc_compiler/hir.dart';

/// Replaces resolved virtual calls after local rewriting put blocks in reverse
/// postorder, so a definition is visited before its uses.
void useDirectCalls(
  HirFunction function,
  Map<HirVirtualCall, HirFunction> direct,
) {
  final replacements = <HirValue, HirValue>{};
  HirValue value(HirValue old) => replacements[old] ?? old;
  for (final block in function.blocks) {
    for (var i = 0; i < block.instructions.length; i++) {
      final old = block.instructions[i];
      final next = switch ((old, direct[old])) {
        (final HirVirtualCall call, final HirFunction target) => _asCall(
          call,
          target,
          value,
        ),
        _ when old.inputs.any(replacements.containsKey) => copyInstruction(
          old,
          value,
        ),
        _ => old,
      };
      if (next != old) {
        replacements[old] = next;
        block.instructions[i] = next;
      }
    }
    final end = block.terminator!;
    if (end case HirInvoke(
      call: final HirVirtualCall call,
      :final onReturn,
      :final onThrow,
    )) {
      if (direct[call] case final target?) {
        HirEdge edge(HirEdge given) =>
            HirEdge(given.target, given.arguments.map(value));
        block.terminator = HirInvoke(
          _asCall(call, target, value),
          edge(onReturn),
          edge(onThrow),
        );
        continue;
      }
    }
    if (end.inputs.any(replacements.containsKey) ||
        end.edges.any((edge) => edge.arguments.any(replacements.containsKey))) {
      block.terminator = copyTerminator(end, value, (block) => block);
    }
  }
}

HirCall _asCall(
  HirVirtualCall call,
  HirFunction target,
  HirValue Function(HirValue) value,
) => HirCall(target, call.inputs.map(value))..place = call.place;
