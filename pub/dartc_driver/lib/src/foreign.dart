part of '../dartc_driver.dart';

extension on _Codegen {
  /// A native call can re-enter through a pointer C already holds. Give each
  /// such call the record in which [enterC] notes the frame. The foreign
  /// operation keeps its own ABI, including any stack arguments.
  void _nativeExits(Map<Declaration, MirFunction> bodies) {
    bodies.updateAll((id, body) {
      if (!body.has(.foreign) ||
          !_hasOp(body, (op) => op is ForeignCall && !op.prototype.leaf)) {
        return body;
      }
      // Successive exits from one activation never overlap. A nested entry
      // gets its own frame and record.
      final record = ValueId(body.valueLimit);
      final words = servesHandles ? noted + isaOf(target).bankWords + 1 : noted;
      final first = body.blocks.first;
      final wrapped = body.withBlocks([
        for (final b in body.blocks)
          b.changed(
            definitions: [
              if (b == first) (record, NewCells(words)),
              for (final (id, op) in b.definitions)
                (
                  id,
                  op is ForeignCall && !op.prototype.leaf
                      ? ForeignCall(
                          op.address,
                          op.prototype,
                          op.arguments,
                          record: record,
                        )
                      : op,
                ),
            ],
          ),
      ]);
      _verifyMir(wrapped, .libraryOptimization, closed: true);
      return wrapped;
    });
  }
}

/// Whether [body] has an operation that passes [test].
bool _hasOp(MirFunction body, bool Function(MirOp) test) =>
    body.blocks.any((b) => b.definitions.any((d) => test(d.$2)));

/// Resolves target-dependent facts while the front end works.
/// MIR keeps only offsets, widths and the value convention at each call.
final class _ForeignTypes(
  Target target,
  final _Assets assets,
  final Program _program, [
  final _ForeignCode? _linked,
]) implements ForeignTypes {
  final NativeTypes types = NativeTypes(target);
  final CAbi abi = .of(target);

  @override
  // RTLD_NOW | RTLD_LOCAL is a loader setting of the destination OS.
  int get localBinding => switch (types.target.kernel) {
    .darwin => 0x02 | 0x04,
    .linux => 0x02,
    // LoadLibrary has no such setting.
    .windows => 0,
  };

  @override
  void checkName(String name, Site at) {
    if (nativeNameProblem(name) case final reason?) {
      final (:path, :line, :column) = _program.positionAt(
        at.source.file,
        at.offset,
      );
      throw AssetFailure(
        '$path:$line:$column: error: not supported yet: a native name containing '
        '$reason (${jsonEncode(name)})',
      );
    }
  }

  @override
  Declaration codeAsset(String? id) => assets.request(id);

  @override
  void opens(Site at) {
    final place = _program.positionAt(at.source.file, at.offset);
    // Functions for several types are read for each.
    assets.opened['$place'] ??= _useAt('DynamicLibrary', place);
  }

  SystemUse _useAt(String name, Position at) =>
      SystemUse(name, at.path, at.line, at.column);

  @override
  ({Declaration resolver, String slot})? symbol(Element target, Site at) {
    final note = nativeAnnotation(target);
    if (note == null) return null;
    checkName(note.symbol, at);
    checkName(note.asset, at);
    final resolver = assets.request(note.asset, symbol: note.symbol);
    assets.declared[resolver] ??= _useAt(
      note.symbol,
      _placeOf(_program, target),
    );
    return (resolver: resolver, slot: _slot(resolver));
  }

  @override
  Declaration? imported(Element target, Site at) {
    if (_linked case final linked?) {
      final note = nativeAnnotation(target);
      if (note != null && linked.holds(note.asset)) {
        return _bound(target, note.symbol, note.asset, linked, at);
      }
    }
    if (types.target.kernel != .windows) return null;
    final note = nativeAnnotation(target);
    if (note == null || !_isOwnAsset(note.asset)) return null;
    final function = Declaration(library: windowsLibrary, name: note.symbol);
    assets.signatures?[function] =
        (target as ExecutableElement).formalParameters.length;
    return function;
  }

  Declaration _bound(
    Element target,
    String symbol,
    String asset,
    _ForeignCode linked,
    Site at,
  ) {
    if (!linked.defines(asset, symbol)) {
      final (:path, :line, :column) = _program.positionAt(
        at.source.file,
        at.offset,
      );
      throw AssetFailure(
        '$path:$line:$column: error: ${linked.fileOf(asset)} has no '
        "'$symbol'",
      );
    }
    assets.demanded.add(asset);
    final function = linked.declare(asset, symbol);
    // A variable has an address like a function, and nothing calls it.
    assets.signatures?[function] = target is ExecutableElement
        ? target.formalParameters.length
        : 0;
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
  ForeignField? variable(Element variable, DartType type) =>
      nativeTypeOf(variable) is FunctionType
      ? null
      : _field(types.variable(variable, type));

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

/// Whether [id] is that of a library of dartc, which looks up its functions in
/// what the system brings.
bool _isOwnAsset(String id) =>
    id.startsWith('dart:') || id.startsWith('dartc:');
