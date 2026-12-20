part of '../dartc_driver.dart';

extension _ProcessImports on _Codegen {
  /// A process handle has an identity and an open bit even when every
  /// requested address belongs to this command. Keep the cells, reads,
  /// writes and closed-handle errors. Only the loader calls disappear.
  ///
  /// A single named open or arbitrary symbol keeps the entire command in
  /// the host's namespace, including both sides of any allocation pair.
  void _bindProcess(Map<Declaration, MirFunction> bodies) {
    final edits = <Declaration, Map<ValueId, MirOp>>{};
    for (final body in bodies.values) {
      late final definitions = body.indexDefinitions();
      for (final block in body.blocks) {
        for (final (id, op) in block.definitions) {
          if (op is! StaticCall) continue;
          final MirOp replacement;
          switch (op.target) {
            case openLibrary:
              final path = definitions[op.arguments.first];
              if (path is! IntLiteral || path.value != 0) return;
              replacement = IntLiteral(1);
            case findSymbol:
              final name = definitions[op.arguments.last];
              if (name case ForeignName(service: final service?)) {
                replacement = FunctionReference(service);
              } else {
                return;
              }
            case closeLibrary:
              replacement = IntLiteral(0);
            default:
              continue;
          }
          (edits[body.declaration] ??= {})[id] = replacement;
        }
      }
    }
    edits.forEach((id, values) {
      final original = bodies[id]!;
      // The native declaration was checked at lookup. Both signatures
      // take one integer register and return a pointer or void. Keep the
      // handle checks where they were, even for an unused function.
      MirOp bind(ValueId v, MirOp op) {
        if (op is ForeignCall) {
          final callee = values[op.address];
          if (callee is FunctionReference) {
            return StaticCall(callee.target, op.arguments);
          }
        }
        return values[v] ?? op;
      }

      final body = original.withBlocks([
        for (final b in original.blocks)
          BasicBlock(
            b.id,
            b.parameters,
            [
              // Only the eliminated loader calls consumed the C strings.
              for (final (v, op) in b.definitions)
                if (op is! ForeignName) (v, bind(v, op)),
            ],
            b.end,
            cold: b.cold,
          ),
      ]);
      _verifyMir(body, .bindingAnalysis, structured: true);
      bodies[id] = body;
    });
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
