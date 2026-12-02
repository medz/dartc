import 'package:dartc_compiler/lir.dart';

/// An outline adds a managed call. A raw address held without its owner may
/// survive an ordinary native instruction, but cannot cross this new safepoint.
final class RegionAddresses(final LirFunction function) {
  late final _unsafe = _unprovenAddresses();
  late final _live = _liveAddresses();

  bool canEnter(LirBlock entry) =>
      !entry.parameters.any(_unsafe.contains) && _live[entry]!.isEmpty;

  /// Reference provenance can cross ordinary integer operations and block
  /// parameters. Function inputs, untyped 64-bit memory and unboxed call
  /// results can contain addresses belonging to their caller.
  Set<LirValue> _unprovenAddresses() {
    final raw = <LirValue>{};
    final consumers = <LirValue, List<LirValue>>{};
    void forward(LirValue input, LirValue output) {
      (consumers[input] ??= []).add(output);
    }

    bool mayHoldAddress(LirType? type) => type != null && type != LirType.ref;
    raw.addAll(function.entry.parameters.where((v) => mayHoldAddress(v.type)));
    for (final b in function.blocks) {
      for (final v in b.instructions) {
        if (!mayHoldAddress(v.type)) continue;
        switch (v) {
          case Convert(op: Conversion.refToInt):
            raw.add(v);
          case Convert(:final operand) || FloatUnary(:final operand):
            forward(operand, v);
          case IntBinary(:final left, :final right) ||
              FloatBinary(:final left, :final right):
            forward(left, v);
            forward(right, v);
          case PtrAdd(:final base, :final offset):
            forward(base, v);
            forward(offset, v);
          case Load() || LirCall() || Resume() || Packed():
            raw.add(v);
          default:
            break;
        }
      }
      for (final e in b.terminator!.edges) {
        final params = e.target.parameters,
            extra = params.length - e.arguments.length;
        for (var i = 0; i < extra; i++) {
          if (mayHoldAddress(params[i].type)) raw.add(params[i]);
        }
        for (final (i, v) in e.arguments.indexed) {
          forward(v, params[i + extra]);
        }
      }
    }
    final work = raw.toList();
    while (work.isNotEmpty) {
      for (final v in consumers[work.removeLast()] ?? const <LirValue>[]) {
        if (raw.add(v)) work.add(v);
      }
    }
    return raw;
  }

  Map<LirBlock, Set<LirValue>> _liveAddresses() {
    final generated = <LirBlock, Set<LirValue>>{},
        defined = <LirBlock, Set<LirValue>>{};
    for (final b in function.blocks) {
      final values = <LirValue>{...b.parameters}, use = <LirValue>{};
      void read(Iterable<LirValue> input) {
        for (final v in input) {
          if (_unsafe.contains(v) && !values.contains(v)) use.add(v);
        }
      }

      for (final i in b.instructions) {
        read(i.inputs);
        values.add(i);
      }
      final end = b.terminator!;
      if (end case Invoke(:final call)) {
        read(call.inputs);
      }
      read(end.inputs);
      for (final edge in end.edges) {
        read(edge.arguments);
      }
      generated[b] = use;
      defined[b] = values;
    }
    bool changed;
    do {
      changed = false;
      for (final b in function.blocks.reversed) {
        final live = generated[b]!, old = live.length;
        for (final e in b.terminator!.edges) {
          live.addAll(
            generated[e.target]!.where((v) => !defined[b]!.contains(v)),
          );
        }
        changed |= old != live.length;
      }
    } while (changed);
    return generated;
  }
}
