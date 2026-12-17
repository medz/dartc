part of 'dartc_isa.dart';

/// Machine code for returning to SSA from a separately compiled callee.
/// The caller has already placed arguments in the platform ABI registers.
/// [body] supplies only self-contained, frame-free instructions, without
/// the final return. The site records their actual location after relaxation.
final class NativeCalls(
  final Set<String> callers,
  final Uint8List? Function(String) body, {
  final ({
    String symbol,
    int payload,
    Uint8List? Function(int bytes, int written) guard,
  })?
  reservation,
});

/// Follow the returned pointer only while the continuation consists of
/// moves from it and consecutive full-word stores into the payload.
final class _Request(
  final int bytes,
  var int next,
  var int base,
  var int written,
);

/// Drop a final tail jump to leave the original call at exactly the same
/// relative position. A successful claim jumps past the call. No other
/// relocation, spill, saved register or register move can survive the join.
Uint8List? callInstructions(
  Fragment code,
  String? fallback, {
  required bool x64,
}) {
  final refs = code.relocations;
  final bytes = code.code;
  if (fallback == null) return refs.isEmpty ? bytes : null;
  if (refs.length != 1) return null;
  final ref = refs.single;
  if (!ref.kind.isCall ||
      ref.symbol != fallback ||
      ref.addend != 0 ||
      ref.offset != bytes.length - 4) {
    return null;
  }
  final pc = ref.offset - (x64 ? 1 : 0);
  if (x64
      ? bytes[pc] != 0xe9
      : ByteData.sublistView(bytes).getUint32(pc, .little) != 0x14000000) {
    return null;
  }
  return Uint8List.sublistView(bytes, 0, pc);
}

/// An inline leaf consumes its target’s sole reference. A reservation
/// leaves its collecting call in place. Local edges, calls and metadata
/// use the same offset map.
final class CallLayout._(final CodePages code, final List<Relocation> refs) {
  final _removed = <int>{};
  final _edits = <(int, int)>[];
  final _sites = <(String, String), InlineSite>{};

  static CallLayout? expand(
    Assembler assembler,
    CodePages source,
    Map<String, int> symbols,
    List<Relocation> refs, {
    required bool x64,
  }) {
    final calls = assembler.calls;
    if (calls == null) return null;
    final seen = <String>{}, shared = <String>{};
    for (final r in refs) {
      if (!seen.add(r.symbol)) shared.add(r.symbol);
    }
    final starts = symbols.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final sites = <Relocation, (int, String, Uint8List, bool)>{};
    var i = 0;
    for (final r in refs) {
      if (!r.kind.isCall || r.addend != 0) continue;
      // A tail jump shares the x64 relocation but has no continuation.
      final pc = r.offset - (x64 ? 1 : 0);
      if (x64 && source.readByte(pc) != 0xe8) continue;
      while (i < starts.length && starts[i].value <= pc) {
        i++;
      }
      if (i == 0 || !calls.callers.contains(starts[i - 1].key)) continue;
      final request = assembler._requests[pc];
      if (request == null && shared.contains(r.symbol)) continue;
      final bytes = request != null
          ? calls.reservation!.guard(request.bytes, request.written)
          : calls.body(r.symbol);
      if (bytes != null) {
        sites[r] = (pc, starts[i - 1].key, bytes, request != null);
      }
    }
    if (sites.isEmpty) return null;
    final result = CallLayout._(
      CodePages(),
      refs.where((r) => sites[r]?.$4 ?? true).toList(),
    );
    var from = 0;
    for (final MapEntry(key: r, value: (pc, owner, bytes, keep))
        in sites.entries) {
      result.code.append(source, from, pc);
      result._sites[(owner, r.symbol)] = (pc: result.code.length, bytes: bytes);
      if (!keep) result._removed.add(r.offset + 4);
      for (final byte in bytes) {
        result.code.byte(byte);
      }
      from = keep ? pc : r.offset + 4;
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
            if (!_removed.contains(p.offset)) p.at(at(p.offset)),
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
