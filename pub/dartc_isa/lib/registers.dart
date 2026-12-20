part of 'allocation.dart';

/// Order slots by their final distance from FP, whichever way the
/// spill area grows. Register indices follow the preserved bank.
final class ManagedFrame(
  final List<Safepoint> _points,
  final List<int> _bank,
  Map<int, int> saved,
  final int Function(int) _distance,
) {
  final Map<int, int> _saved = {
    for (final (i, reg) in _bank.indexed) i: ?saved[reg],
  };

  void safepoint(int pc, [List<Location> live = const []]) {
    List<int>? slots, registers;
    for (final at in live) {
      if (at.isRegister) {
        final index = _bank.indexOf(at.register);
        assert(index >= 0);
        (registers ??= []).add(index);
      } else {
        (slots ??= []).add(_distance(at.slot));
      }
    }
    slots?.sort();
    registers?.sort();
    _points.add(
      Safepoint(
        pc,
        slots ?? const [],
        registers: registers ?? const [],
        saved: _saved,
      ),
    );
  }
}

/// Physical registers available to the scan and the calling convention
/// used to prefer locations for arguments and results.
final class RegisterFile({
  required final List<int> words,
  required final List<int> doubles,
  required final List<int> preserved,
  required final List<int> preservedDoubles,
  required final Iterable<(ValueId, int)> Function(List<ValueId>, CallSignature)
  arguments,
  required final int Function(CallSignature) result,

  /// Input and clobber registers of an integer division.
  final ({int quotient, int remainder})? division,
  final List<int> wordResults = const [],
  final List<int> floatingResults = const [],

  /// Addition and multiplication can read one source directly from memory.
  final bool memoryArithmetic = false,
}) {
  /// Independent result banks are consumed in memory order.
  List<int> results(CallSignature signature) {
    var word = 0, fp = 0;
    return [
      for (final floating in signature.resultBanks)
        floating ? floatingResults[fp++] : wordResults[word++],
    ];
  }
}
