import 'package:dartc_object/dartc_object.dart';

/// A position in one instruction stream, bound once, in bytes.
final class CodeLabel() {
  late final int _offset;
  int get offset => _offset;
}

/// The finished section and, if any instructions grew, the map from the
/// original byte positions of return addresses and other metadata.
final class Assembly(
  final TextSection text, {
  final int Function(int)? finalOffset,
});

/// A stream of selected instructions with physical register operands.
/// Targets expose their own arithmetic, conditions and addressing modes.
abstract base class Assembler() {
  int get offset;

  void bind(CodeLabel label) => label._offset = offset;
  void jump(CodeLabel label);
  void call(String symbol);

  /// A branch to [hit] skips the call. Only its missed edge can collect.
  int callOnMiss(String symbol, CodeLabel hit, void Function() commit) {
    final done = CodeLabel();
    call(symbol);
    final pc = offset;
    jump(done);
    bind(hit);
    commit();
    bind(done);
    return pc;
  }

  void ret();
  void breakpoint();
  void constant(int register, int value);
  void mov(int destination, int source);

  /// Resolves local labels and publishes symbol and relocation positions
  /// in the same layout. [symbols] uses the offsets recorded during emission.
  Assembly finish([Map<String, int> symbols = const {}]);
}

/// The representation in memory of a 64-bit integer or double register.
/// Narrow loads extend to the full register, stores narrow to this format.
enum Access(final int bytes) {
  i8(1),
  u8(1),
  i16(2),
  u16(2),
  i32(4),
  u32(4),
  i64(8),
  f32(4),
  f64(8),
}
