part of '../coff.dart';

/// Where the code of a function starts and where the description of how it was
/// entered does: at a place among the descriptions, or where [described] says.
/// The end is there if the description does not tell it.
final class CodeEntry(
  final int start,
  final int? end,
  final int entry, [
  final FrameEntry? described,
]);

/// What the system needs to find the caller of each function with a frame.
/// Every entry refers to addresses relative to the image: the start of the code,
/// its end if the description does not tell that, and how it was entered.
final class CoffUnwinding(List<CodeFrame> frames, CoffMachine machine) {
  /// The descriptions of how functions are entered. Equal ones are shared.
  late final Uint8List entries;

  /// The code of each function, with where its description starts.
  final functions = <CodeEntry>[];

  this {
    final out = ByteWriter(.little), shared = <String, int>{};
    for (final CodeFrame(:start, :end, :steps, entry: given) in frames) {
      if (given != null) {
        functions.add(CodeEntry(start, machine == .x64 ? end : null, 0, given));
        continue;
      }
      final entry = switch (machine) {
        .x64 => _x64Entry(steps),
        .arm64 => _arm64Entry(steps, end - start),
      };
      final at = shared.putIfAbsent(String.fromCharCodes(entry), () {
        final at = out.length;
        out.bytes(entry);
        return at;
      });
      functions.add(CodeEntry(start, machine == .x64 ? end : null, at));
    }
    entries = out.finish();
  }
}

/// UNWIND_INFO of version 1. Its codes undo [steps] from the last to the
/// first. The stack pointer stays where they leave it, so the description
/// needs no frame register.
Uint8List _x64Entry(List<FrameStep> steps) {
  const push = 0, allocateLarge = 1, allocateSmall = 2, saveVector = 8;
  final codes = <int>[];
  void code(FrameStep step, int operation, int info, [int? word]) {
    if (step.end > 0xff) {
      throw ImageError('A function takes ${step.end} bytes to enter.');
    }
    codes.add(step.end | operation << 8 | info << 12);
    if (word != null) codes.add(word);
  }

  for (final step in steps.reversed) {
    switch (step) {
      case PushStep(:final register):
        code(step, push, register);
      case AllocateStep(:final bytes) when bytes <= 128:
        code(step, allocateSmall, bytes ~/ 8 - 1);
      case AllocateStep(:final bytes) when bytes < 8 << 16:
        code(step, allocateLarge, 0, bytes ~/ 8);
      case AllocateStep(:final bytes):
        code(step, allocateLarge, 1, bytes & 0xffff);
        codes.add(bytes >> 16);
      case VectorStep(:final register, :final offset):
        code(step, saveVector, register, offset ~/ 16);
      case SaveStep() || RecordStep() || TouchStep():
        throw ArgumentError.value(step);
    }
  }
  final out = ByteWriter(.little)
    ..u8(1)
    ..u8(steps.last.end)
    ..u8(codes.length)
    ..u8(0);
  codes.forEach(out.u16);
  return (out..align(4)).finish();
}
