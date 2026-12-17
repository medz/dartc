part of 'dartc_isa.dart';

/// Machine code for returning to SSA from a separately compiled callee.
/// The caller has already placed arguments in the platform ABI registers.
/// [body] supplies only self-contained, frame-free instructions, without
/// the final return. The site records their actual location after relaxation.
final class LeafCalls(
  final Set<String> callers,
  final Uint8List? Function(String) body,
);

/// Expand a single direct call only when it consumes the sole reference
/// to its target. Local edges and all metadata use the same offset map.
final class CallLayout._(final CodePages code, final List<Relocation> refs) {
  final _edits = <(int, int)>[];
  final _sites = <(String, String), InlineSite>{};

  static CallLayout? expand(
    LeafCalls? calls,
    CodePages source,
    Map<String, int> symbols,
    List<Relocation> refs, {
    required bool x64,
  }) {
    if (calls == null) return null;
    final once = <String, Relocation?>{};
    for (final r in refs) {
      once[r.symbol] = once.containsKey(r.symbol) ? null : r;
    }
    final starts = symbols.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final sites = <Relocation, (int, String, Uint8List)>{};
    var i = 0;
    for (final r in once.values.nonNulls) {
      if (!r.kind.isCall || r.addend != 0) continue;
      // A tail jump shares the x64 relocation but has no continuation.
      final pc = r.offset - (x64 ? 1 : 0);
      if (x64 && source.readByte(pc) != 0xe8) continue;
      while (i < starts.length && starts[i].value <= pc) {
        i++;
      }
      if (i == 0 || !calls.callers.contains(starts[i - 1].key)) continue;
      final bytes = calls.body(r.symbol);
      if (bytes != null) sites[r] = (pc, starts[i - 1].key, bytes);
    }
    if (sites.isEmpty) return null;
    final result = CallLayout._(
      CodePages(),
      refs.where((r) => !sites.containsKey(r)).toList(),
    );
    var from = 0;
    for (final MapEntry(key: r, value: (pc, owner, bytes)) in sites.entries) {
      result.code.append(source, from, pc);
      result._sites[(owner, r.symbol)] = (pc: result.code.length, bytes: bytes);
      for (final byte in bytes) {
        result.code.byte(byte);
      }
      from = r.offset + 4;
      result._edits.add((from, result.code.length - from));
    }
    result.code.append(source, from, source.length);
    return result;
  }

  int offset(int pc) {
    var lo = 0, hi = _edits.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_edits[mid].$1 <= pc) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo == 0 ? pc : pc + _edits[lo - 1].$2;
  }

  CodeLabel label(CodeLabel original) =>
      CodeLabel().._offset = offset(original.offset);

  Assembly finish(
    Uint8List text,
    Map<String, int> symbols,
    List<Safepoint> safepoints, {
    int Function(int)? relax,
  }) {
    int at(int pc) => relax?.call(offset(pc)) ?? offset(pc);
    final removed = {for (final (end, _) in _edits) end};
    return Assembly(
      TextSection.take(
        text,
        {for (final e in symbols.entries) e.key: at(e.value)},
        [
          for (final r in refs)
            Relocation(at(r.offset), r.kind, r.symbol, r.addend),
        ],
        [
          for (final p in safepoints)
            if (!removed.contains(p.offset)) p.at(at(p.offset)),
        ],
        {
          for (final MapEntry(:key, :value) in _sites.entries)
            key: (pc: relax?.call(value.pc) ?? value.pc, bytes: value.bytes),
        },
      ),
      finalOffset: at,
    );
  }
}
