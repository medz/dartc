import 'package:dartc/compiler.dart' show Target;

import 'kernel.dart';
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
  sysvX64,
  windowsArm64,
  windowsX64;

  static CAbi of(Target target) =>
      switch ((target.kernel, target.architecture)) {
        (.darwin, .arm64) => darwinArm64,
        (.linux, .arm64) => aapcs64,
        (.darwin || .linux, .x64) => sysvX64,
        (.windows, .arm64) => windowsArm64,
        (.windows, .x64) => windowsX64,
      };

  /// Classify both sides of a prototype. Darwin passes variable arguments in
  /// words of the stack, the others like named ones. On ARM64, Windows passes
  /// all arguments of a function that takes some in words.
  NativeCall? classify(NativeSignature signature) {
    if (this == windowsX64) return _classifySlots(signature);
    final result = _classify(signature.result, result: true);
    if (result == null) return null;
    if (this == windowsArm64 && signature.fixedCount != null) {
      return _classifyWords(signature, result);
    }
    final arguments = <Placement>[];
    var words = switch (this) {
      darwinArm64 || aapcs64 || windowsArm64 => 8,
      _ => result.indirect ? 5 : 6,
    };
    var floats = 8, stack = 0;
    for (final (i, declared) in signature.parameters.indexed) {
      final varies = signature.isVariable(i);
      final type = varies ? _promoted(declared) : declared;
      if (varies && this == darwinArm64) words = floats = 0;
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
        darwinArm64 when varies => 8,
        darwinArm64 => type is NativeCompound ? value.stride : type.alignment,
        _ => 8,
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

  /// The arguments are laid out as on the stack, but eight registers take the
  /// place of the first eight words.
  NativeCall? _classifyWords(NativeSignature signature, Placement result) {
    const registers = 8;
    final arguments = <Placement>[];
    var word = 0;
    for (final (i, declared) in signature.parameters.indexed) {
      final type = signature.isVariable(i) ? _promoted(declared) : declared;
      if (type is NativeVoid || type is NativeArray || type.size == 0) {
        return null;
      }
      final indirect = type.size > 16;
      final words = indirect ? 1 : (type.size + 7) ~/ 8;
      if (word >= registers) {
        arguments.add(
          Placement(type, const [], stack: 8 * (word - 8), indirect: indirect),
        );
      } else if (word + words <= registers) {
        arguments.add(
          Placement(type, List.filled(words, false), indirect: indirect),
        );
      } else {
        // One word is in the last register and the other on the stack.
        return null;
      }
      word += words;
    }
    final spilled = word < registers ? 0 : word - registers;
    return (
      arguments: arguments,
      result: result,
      stackBytes: alignTo(8 * spilled, 16),
    );
  }

  /// Every value takes one slot of eight bytes, and so does the address of
  /// the result, before the others. Four slots are in registers, for which the
  /// caller leaves space on the stack as well.
  NativeCall? _classifySlots(NativeSignature signature) {
    const registers = 4;
    final result = _slot(signature.result);
    if (result == null) return null;
    final arguments = <Placement>[];
    var slot = result.indirect ? 1 : 0;
    for (final (i, declared) in signature.parameters.indexed) {
      final value = _slot(
        signature.isVariable(i) ? _promoted(declared) : declared,
      );
      if (value == null || value.type is NativeVoid) return null;
      arguments.add(
        slot < registers
            ? value
            : Placement(
                value.type,
                const [],
                stack: 8 * slot,
                indirect: value.indirect,
              ),
      );
      slot++;
    }
    return (
      arguments: arguments,
      // The address of an indirect result is no lane of its own.
      result: result.indirect
          ? Placement(result.type, const [], indirect: true)
          : result,
      stackBytes: alignTo(8 * (slot < registers ? registers : slot), 16),
    );
  }

  /// A compound that is as large as an integer goes like one. Another goes by
  /// the address of a copy.
  static Placement? _slot(NativeType type) => switch (type) {
    NativeVoid() => Placement(type, const []),
    NativeArray() || NativeCompound(size: 0) => null,
    NativeCompound(size: 1 || 2 || 4 || 8) => Placement(type, const [false]),
    NativeCompound() => Placement(type, const [false], indirect: true),
    _ => Placement(type, [type is NativeFloating]),
  };

  /// C passes no variable argument that is narrower than an int or a double.
  static NativeType _promoted(NativeType type) => switch (type) {
    NativeInteger(size: < 4) ||
    NativeBoolean() => const NativeInteger(4, isSigned: true),
    NativeFloating(size: 4) => const NativeFloating(8),
    _ => type,
  };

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
