part of '../dartc_driver.dart';

/// Resolve target-dependent facts while the analyzer session is alive.
/// MIR keeps only offsets, widths and the value convention at each call.
final class _ForeignTypes(Target target) implements ForeignTypes {
  final NativeTypes types = NativeTypes(target);
  CAbi get abi => types.abi;

  @override
  // RTLD_NOW | RTLD_LOCAL is a loader setting of the destination OS.
  int get localBinding => switch (types.target.system) {
    .macos => 0x02 | 0x04,
    .linux => 0x02,
  };

  @override
  ForeignStorage? storage(DartType type) {
    final native = types.of(type);
    return native == null ||
            native is NativeVoid ||
            native is NativeArray ||
            native is NativeHandle ||
            native.size == 0
        ? null
        : _storage(native);
  }

  @override
  (int, ForeignStorage)? field(FieldElement field) {
    final owner = field.enclosingElement;
    if (owner is! InterfaceElement || !NativeTypes.isCompound(owner)) {
      return null;
    }
    final f = types.field(owner, field);
    if (f == null || f.type is NativeArray || f.type is NativeHandle) {
      return null;
    }
    return (f.offset, _storage(f.type));
  }

  @override
  ForeignPrototype? lookup(FunctionType native, FunctionType dart) {
    final signature = lookupSignature(types, native, dart);
    return signature == null ? null : classify(signature);
  }

  ForeignPrototype? classify(NativeSignature signature) {
    final call = abi.classify(signature);
    if (call == null) return null;
    ForeignValue value(Placement p) => ForeignValue(
      _storage(p.type),
      p.floating,
      stride: p.stride,
      stack: p.stack,
      indirect: p.indirect,
    );
    return ForeignPrototype(
      call.arguments.map(value).toList(),
      value(call.result),
      call.stackBytes,
    );
  }

  ForeignStorage _storage(NativeType t) => ForeignStorage(switch (t) {
    NativeInteger(isSigned: true) => .signed,
    NativeInteger() || NativeBoolean() => .unsigned,
    NativeFloating() => .floating,
    NativeCompound() => .aggregate,
    NativePointer() => .pointer,
    NativeArray() || NativeVoid() => .none,
  }, t.size);
}
