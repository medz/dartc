import 'types.dart';

/// Placement of a single C value. Registers are numbered independently in
/// the two banks, in argument order. A stack offset is relative to the
/// caller's SP at the call, before the return address is pushed.
final class const Placement(
  final NativeType type,
  final List<bool> floating, {
  final int stride = 8,
  final int? stack,
  final bool indirect = false,
});

typedef NativeCall = ({
  List<Placement> arguments,
  Placement result,
  int stackBytes,
});

/// Select by platform ABI, not instruction set. For example Darwin packs
/// spilled scalars while ELF AArch64 advances by whole eightbytes.
enum CAbi() {
  darwinArm64,
  aapcs64,
  sysvX64;

  /// Classify both sides of a fixed prototype. Handle lifetimes and
  /// variadic promotions do not follow the rules for these calls.
  NativeCall? classify(NativeSignature signature) {
    if (signature.fixedCount != null || signature.hasHandles) return null;
    final result = _classify(signature.result, result: true);
    if (result == null) return null;
    final arguments = <Placement>[];
    var words = switch (this) {
      darwinArm64 || aapcs64 => 8,
      sysvX64 => result.indirect ? 5 : 6,
    };
    var floats = 8, stack = 0;
    for (final type in signature.parameters) {
      final value = _classify(type, result: false);
      if (value == null) return null;
      final fp = value.floating.where((f) => f).length;
      final gp = value.floating.length - fp;
      if (gp <= words && fp <= floats && gp + fp != 0) {
        arguments.add(value);
        words -= gp;
        floats -= fp;
        continue;
      }
      // AAPCS64 C.3/C.13 exhaust the affected bank. System V reverts
      // the tentative register assignments for the entire argument.
      if (this != sysvX64) {
        if (fp != 0) floats = 0;
        if (gp != 0) words = 0;
      }
      // Darwin spills scalars at their natural width. A composite uses
      // the width of its ABI lanes even when its fields are packed.
      final slot = switch (this) {
        darwinArm64 => type is NativeCompound ? value.stride : type.alignment,
        aapcs64 || sysvX64 => 8,
      };
      stack = alignTo(stack, slot);
      arguments.add(
        Placement(type, const [], stack: stack, indirect: value.indirect),
      );
      stack += value.indirect ? 8 : alignTo(type.size, slot);
    }
    return (
      arguments: arguments,
      result: result,
      stackBytes: alignTo(stack, 16),
    );
  }

  Placement? _classify(NativeType type, {required bool result}) {
    if (type is NativeVoid) return result ? Placement(type, const []) : null;
    if (type is NativeArray || type.size == 0) return null;
    if (type is! NativeCompound) {
      return Placement(type, [type is NativeFloating]);
    }
    if (this == sysvX64) {
      if (type.size > 16) return Placement(type, const [], indirect: result);
      final banks = List.filled((type.size + 7) ~/ 8, true);
      if (!_merge(type, 0, banks)) {
        return Placement(type, const [], indirect: result);
      }
      return Placement(type, banks);
    }
    final width = _homogeneous(type);
    if (width != 0 && type.size <= 4 * width) {
      return Placement(
        type,
        List.filled(type.size ~/ width, true),
        stride: width,
      );
    }
    if (type.size > 16) {
      return Placement(type, result ? const [] : const [false], indirect: true);
    }
    return Placement(type, List.filled((type.size + 7) ~/ 8, false));
  }
}

/// System V AMD64 §3.2.3. In each eightbyte, INTEGER dominates SSE.
/// A misaligned field, even below a nested union, forces MEMORY.
bool _merge(NativeType type, int at, List<bool> banks) {
  if (at % type.alignment != 0) return false;
  if (type is NativeCompound) {
    for (final (i, field) in type.fields.indexed) {
      if (!_merge(field, at + type.offsets[i], banks)) return false;
    }
  } else if (type is NativeArray) {
    for (var i = 0; i < type.count; i++) {
      if (!_merge(type.element, at + i * type.element.size, banks)) {
        return false;
      }
    }
  } else if (type is! NativeFloating) {
    banks[at ~/ 8] = false;
  }
  return true;
}

/// AAPCS64 §5.10.5 and §6.8. The homogeneous base is determined after
/// layout. Alternatives in a union occupy the same lanes.
int _homogeneous(NativeType type) {
  if (type is NativeFloating) return type.size;
  if (type is NativeArray) return _homogeneous(type.element);
  if (type is! NativeCompound) return 0;
  var width = 0;
  for (final field in type.fields) {
    final part = _homogeneous(field);
    if (part == 0 || width != 0 && part != width) return 0;
    width = part;
  }
  return width;
}
