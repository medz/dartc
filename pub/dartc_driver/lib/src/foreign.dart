part of '../dartc_driver.dart';

extension on _Codegen {
  /// A native call can re-enter through a pointer C already holds. Publish a
  /// stack map before each such call and restore the link on return. The
  /// foreign operation keeps its own ABI, including any stack arguments.
  void _nativeExits(Map<Declaration, MirFunction> bodies) {
    bodies.updateAll((id, body) {
      bool calls(BasicBlock<MirOp> b) =>
          b.definitions.any((d) => _callsBack(d.$2));
      if (!body.blocks.any(calls)) return body;
      var next = body.valueLimit;
      // Successive exits from one activation never overlap. A nested entry
      // gets its own frame and record.
      final record = ValueId(next++);
      final leaves = servesHandles;
      final words = leaves ? noted + _bankWords(target) + 3 : 3;
      BasicBlock<MirOp> wrap(BasicBlock<MirOp> b) {
        final first = b == body.blocks.first;
        if (!first && !calls(b)) return b;
        final defs = <(ValueId, MirOp)>[if (first) (record, NewCells(words))];
        for (final d in b.definitions) {
          if (_callsBack(d.$2)) {
            final previous = ValueId(next++);
            defs.add((previous, StaticCall(suspendNative, [record])));
            if (leaves) {
              final call = d.$2 as ForeignCall, through = ValueId(next++);
              defs
                ..add((
                  ValueId(next++),
                  WriteCell(record, noted - 1, call.address),
                ))
                ..add((through, FunctionReference(enterC)))
                ..add((
                  d.$1,
                  ForeignCall(through, call.prototype, call.arguments),
                ));
            } else {
              defs.add(d);
            }
            defs.add((ValueId(next++), StaticCall(resumeNative, [previous])));
          } else {
            defs.add(d);
          }
        }
        return b.changed(definitions: defs);
      }

      final wrapped = body.withBlocks(body.blocks.map(wrap));
      _verifyMir(wrapped, .libraryOptimization, closed: true);
      return wrapped;
    });
  }
}

/// Whether [op] can run a function of the program before it returns.
bool _callsBack(MirOp op) => op is ForeignCall && !op.prototype.leaf;

/// Resolve target-dependent facts while the analyzer session is alive.
/// MIR keeps only offsets, widths and the value convention at each call.
final class _ForeignTypes(Target target, final _Assets assets)
    implements ForeignTypes {
  final NativeTypes types = NativeTypes(target);
  CAbi get abi => types.abi;

  @override
  // RTLD_NOW | RTLD_LOCAL is a loader setting of the destination OS.
  int get localBinding => switch (types.target.kernel) {
    .darwin => 0x02 | 0x04,
    .linux => 0x02,
    // LoadLibrary has no such setting.
    .windows => 0,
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
  ({Declaration resolver, String slot})? symbol(Element target, AstNode at) {
    final note = nativeAnnotation(target);
    if (note == null) return null;
    checkName(note.symbol, at);
    checkName(note.asset, at);
    final resolver = assets.request(note.asset, symbol: note.symbol);
    return (resolver: resolver, slot: _slot(resolver));
  }

  @override
  Declaration? imported(Element target) {
    if (types.target.kernel != .windows) return null;
    final note = nativeAnnotation(target);
    if (note == null || !note.asset.startsWith('dart:')) return null;
    final function = Declaration(library: windowsLibrary, name: note.symbol);
    assets.signatures?[function] =
        (target as ExecutableElement).formalParameters.length;
    return function;
  }

  @override
  ForeignPrototype? prototype(ExecutableElement target) =>
      switch (nativeTypeOf(target)) {
        final FunctionType type => _lookup(
          type,
          target.type,
          isLeaf: nativeAnnotation(target)!.isLeaf,
        ),
        _ => null,
      };

  @override
  ForeignStorage? storage(DartType type) {
    final native = types.of(type);
    return native == null || native.size == 0 ? null : _storage(native);
  }

  @override
  ForeignField? field(FieldElement field) {
    final owner = field.enclosingElement as InterfaceElement;
    return _field(types.field(owner, field));
  }

  @override
  ForeignField? variable(PropertyInducingElement variable) =>
      _field(types.variable(variable));

  ForeignField? _field(NativeField? field) => switch (field) {
    null => null,
    (
      :final offset,
      :final type,
      :final dimensions,
      :final isVariable,
      element: _,
    ) =>
      (
        offset: offset,
        bytes: type.size,
        storage: _storage(type),
        dimensions: dimensions,
        isVariable: isVariable,
      ),
  };

  @override
  ForeignPrototype? lookup(
    FunctionType native,
    FunctionType dart, {
    bool callback = false,
  }) => _lookup(native, dart, callback: callback);

  ForeignPrototype? _lookup(
    FunctionType native,
    FunctionType dart, {
    bool callback = false,
    bool isLeaf = false,
  }) {
    final signature = lookupSignature(types, native, dart, callback: callback);
    return signature == null ? null : classify(signature, isLeaf: isLeaf);
  }

  ForeignPrototype? classify(NativeSignature signature, {bool isLeaf = false}) {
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
      variadic: signature.fixedCount != null,
      leaf: isLeaf,
    );
  }

  ForeignStorage _storage(NativeType t) => ForeignStorage(switch (t) {
    NativeInteger(isSigned: true) => .signed,
    NativeInteger() || NativeBoolean() => .unsigned,
    NativeFloating() => .floating,
    NativeCompound() => .aggregate,
    NativeHandle() => .handle,
    NativePointer() => .pointer,
    NativeArray() || NativeVoid() => .none,
  }, t.size);
}
