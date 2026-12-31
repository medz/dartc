part of '../dartc_runtime.dart';

/// A closed command can reserve exactly its request when it will never
/// use the cursor again. Inspect every lowered function and every edge
/// before selecting the allocator. A single call site inside a loop does
/// not imply a single execution.
final class InitialGrant(final Declaration entry, final String symbol) {
  bool _eligible = true;
  int? _bytes;

  int? get bytes => _eligible ? _bytes : null;

  /// Takes over what [other] found in other functions.
  void join(InitialGrant other) {
    _eligible = _eligible && other._eligible;
    _bytes ??= other._bytes;
  }

  void inspect(LirFunction body) {
    if (!_eligible) return;
    final owner = body.declaration == entry;
    final first = body.blocks.first;
    for (final b in body.blocks) {
      if (owner && b.end.edges.any((e) => e.block == first.id)) {
        _eligible = false;
        return;
      }
      for (final (_, op) in b.definitions) {
        switch (op) {
          case CallDirect(target: allocateObject, arguments: [final size, ...])
              when owner && b.id == first.id && _bytes == null:
            for (final (id, def) in b.definitions) {
              if (id == size &&
                  def is ConstI64 &&
                  def.bits >= _minimum &&
                  def.bits <= const HeapSpace().objects) {
                _bytes = def.bits;
                break;
              }
            }
            if (_bytes != null) continue;
          case CallDirect(:final target, :final collects)
              when collects ||
                  target == entry ||
                  target == allocateObject ||
                  target == rememberStore ||
                  target == rememberElement:
          case CallAddress():
          case DataAddress(symbol: final key)
              when key == symbol || key == heapState:
            break;
          default:
            continue;
        }
        _eligible = false;
        return;
      }
    }
  }
}
