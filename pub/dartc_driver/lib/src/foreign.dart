part of '../dartc_driver.dart';

/// A named handle searches the requested library and its dependencies.
/// Only a process lookup can observe the command's other libraries.
bool _opensProcess(MirFunction body) {
  if (!body.callees.contains(openLibrary)) return false;
  final ops = body.indexDefinitions();
  for (final op in ops.values) {
    if (op case StaticCall(target: openLibrary, :final arguments)
        when ops[arguments.first] is! ForeignName) {
      return true;
    }
  }
  return false;
}

extension on ObjectPlan {
  /// A native function can call back through any pointer it already holds.
  /// Classify the whole closed image before identifying collecting callers.
  void _nativeExits(Map<Declaration, MirFunction> bodies) {
    MirOp suspend(Declaration owner, ForeignCall call) {
      bool word(ForeignValue p) =>
          p.storage.bytes == 8 &&
          !p.indirect &&
          p.stack == null &&
          p.storage.format != .floating &&
          p.storage.format != .aggregate;
      final abi = call.prototype;
      final count = call.arguments.length + 1;
      if (!abi.arguments.every(word) ||
          abi.result.storage.format != .none && !word(abi.result) ||
          !_fits(count, const CallSignature())) {
        throw _reason('reentrant native call outside the word ABI', owner);
      }
      final target = (library: nativeExitScope, name: 'call$count');
      _code._exits[target] = count;
      _code._signatures?[target] = count;
      return StaticCall(target, [call.address, ...call.arguments]);
    }

    bodies.updateAll((id, body) {
      bool calls(BasicBlock<MirOp> b) =>
          b.definitions.any((d) => d.$2 is ForeignCall);
      if (!body.blocks.any(calls)) return body;
      return body.withBlocks([
        for (final b in body.blocks)
          if (calls(b))
            BasicBlock(
              b.id,
              b.parameters,
              [
                for (final (v, op) in b.definitions)
                  (v, op is ForeignCall ? suspend(id, op) : op),
              ],
              b.end,
              cold: b.cold,
            )
          else
            b,
      ]);
    });
  }
}

extension on _Codegen {
  Iterable<Fragment> _exitCode(Set<String> libraries, bool hostLinked) sync* {
    for (final MapEntry(key: exit, value: count) in _exits.entries) {
      final pair = nativeExit(exit, count);
      final arities = {for (final fn in pair) fn.declaration: count};
      for (final fn in pair) {
        if (_signatures != null) verifyLir(fn, arities);
        yield _compileService(
          target,
          fn,
          libraries,
          _serviceSymbol,
          hostLinked: hostLinked,
        );
      }
    }
  }
}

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
  ForeignPrototype? lookup(
    FunctionType native,
    FunctionType dart, {
    bool callback = false,
  }) {
    final signature = lookupSignature(types, native, dart, callback: callback);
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
