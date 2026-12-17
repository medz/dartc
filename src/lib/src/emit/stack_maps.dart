import 'dart:typed_data';

/// Where the call returning to [returnOffset] continues if it throws.
///
/// The code at [target] finds its frame's address, the exception and the trace
/// in registers. Offsets are from the start of the code.
final class const ThrowTarget(final int returnOffset, final int target);

/// Encodes [targets], which are sorted, for the runtime to search: their count
/// and the two offsets of each, as 32-bit words.
Uint8List encodeThrowTargets(List<ThrowTarget> targets) {
  final data = ByteData((1 + targets.length * 2) * 4)
    ..setInt32(0, targets.length, .little);
  for (final (i, ThrowTarget(:returnOffset, :target)) in targets.indexed) {
    data
      ..setInt32(4 + i * 8, returnOffset, .little)
      ..setInt32(8 + i * 8, target, .little);
  }
  return data.buffer.asUint8List();
}
