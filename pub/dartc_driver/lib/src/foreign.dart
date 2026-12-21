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

extension on ObjectPlan {
  /// A native call can re-enter through a pointer C already holds. Publish a
  /// stack map before each such call and restore the link on return. The
  /// foreign operation keeps its own ABI, including any stack arguments.
  void _nativeExits(Map<Declaration, MirFunction> bodies) {
    bodies.updateAll((id, body) {
      bool calls(BasicBlock<MirOp> b) =>
          b.definitions.any((d) => d.$2 is ForeignCall);
      if (!body.blocks.any(calls)) return body;
      var next = body.valueLimit;
      // Successive exits from one activation never overlap. A nested entry
      // gets its own frame and record.
      final record = ValueId(next++);
      BasicBlock<MirOp> wrap(BasicBlock<MirOp> b) {
        final first = b == body.blocks.first;
        if (!first && !calls(b)) return b;
        final defs = <(ValueId, MirOp)>[if (first) (record, NewCells(3))];
        for (final d in b.definitions) {
          if (d.$2 is ForeignCall) {
            final previous = ValueId(next++);
            defs
              ..add((previous, StaticCall(suspendNative, [record])))
              ..add(d)
              ..add((ValueId(next++), StaticCall(resumeNative, [previous])));
          } else {
            defs.add(d);
          }
        }
        return BasicBlock(b.id, b.parameters, defs, b.end, cold: b.cold);
      }

      final wrapped = body.withBlocks(body.blocks.map(wrap));
      _code._verifyMir(wrapped, .libraryOptimization, closed: true);
      return wrapped;
    });
  }
}

/// Resolve target-dependent facts while the analyzer session is alive.
/// MIR keeps only offsets, widths and the value convention at each call.
final class _ForeignTypes(Target target, final _Assets assets)
    implements ForeignTypes {
  final NativeTypes types = NativeTypes(target);
  CAbi get abi => types.abi;

  @override
  // RTLD_NOW | RTLD_LOCAL is a loader setting of the destination OS.
  int get localBinding => switch (types.target.system) {
    .macos => 0x02 | 0x04,
    .linux => 0x02,
  };

  @override
  void checkName(String name, AstNode at) {
    if (nativeNameProblem(name) case final reason?) {
      final (:path, :line, :column) = _position(at);
      throw AssetFailure(
        '$path:$line:$column: Not supported yet: a native name containing '
        '$reason (${jsonEncode(name)}).',
      );
    }
  }

  @override
  Declaration codeAsset(String? id) => assets.request(id);

  @override
  ({Declaration resolver, String slot, ForeignPrototype prototype})? binding(
    ExecutableElement target,
    AstNode at,
  ) {
    final note = nativeAnnotation(target);
    if (note == null) return null;
    checkName(note.symbol, at);
    checkName(note.asset, at);
    final type = nativeTypeOf(target);
    if (type is! FunctionType) return null;
    final prototype = lookup(type, target.type);
    if (prototype == null) return null;
    final resolver = assets.request(note.asset, symbol: note.symbol);
    return (resolver: resolver, slot: _slot(resolver), prototype: prototype);
  }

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
