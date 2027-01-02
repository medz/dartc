part of '../dartc_object.dart';

/// Ignore the name of a private function and which other candidates it calls, never
/// the target of another reference or the roots at any call. The hash only
/// selects candidates.
final class _PrivateBody(
  final Fragment f,
  final Map<String, Fragment> _candidates,
) {
  @override
  late final int hashCode = Object.hash(
    Object.hashAll(f.code),
    Object.hashAll(f.relocations.map(_target)),
  );

  String? _target(Relocation r) =>
      _candidates.containsKey(r.symbol) ? null : r.symbol;

  static bool _words(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// A trace shows a line, which one of two functions would lose.
  static bool _sameLines(List<CallLine> a, List<CallLine> b) {
    if (a.followedBy(b).firstOrNull?.isNoted ?? false) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) {
    if (other is! _PrivateBody) return false;
    final g = other.f;
    if (f.relocations.length != g.relocations.length ||
        f.safepoints.length != g.safepoints.length ||
        f.exit != g.exit ||
        !_words(f.code, g.code) ||
        !_sameLines(f.lines, g.lines)) {
      return false;
    }
    for (var i = 0; i < f.relocations.length; i++) {
      final a = f.relocations[i], b = g.relocations[i];
      if (a.kind != b.kind ||
          _target(a) != _target(b) ||
          a.offset != b.offset ||
          a.addend != b.addend) {
        return false;
      }
    }
    for (var i = 0; i < f.safepoints.length; i++) {
      final a = f.safepoints[i], b = g.safepoints[i];
      if (a.offset != b.offset ||
          !_words(a.slots, b.slots) ||
          !_words(a.registers, b.registers) ||
          a.saved.length != b.saved.length) {
        return false;
      }
      for (final key in a.saved.keys) {
        if (a.saved[key] != b.saved[key]) return false;
      }
    }
    return true;
  }
}
