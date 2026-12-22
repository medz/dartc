part of '../dartc_frontend.dart';

/// A final local list with a known constructor, as its storage and length.
/// Nothing else can name it, so an access needs no list object.
final class const _Bytes({required final bool booleans}) implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer, .word];

  @override
  String get key => booleans ? 'flags' : 'bytes';
}

/// Whether a list variable is only indexed or asked for its length.
final class _IndexedOnly(final VariableElement variable)
    extends RecursiveAstVisitor<void> {
  bool holds = true;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.element != variable) return;
    holds &= switch (node.parent) {
      IndexExpression(:final target, isNullAware: false) => target == node,
      PrefixedIdentifier(:final identifier) => identifier.name == 'length',
      _ => false,
    };
  }
}

extension on _Builder {
  bool _indexedOnly(VariableElement v) {
    final uses = _IndexedOnly(v);
    sources._bodyOf(element)?.accept(uses);
    return uses.holds;
  }

  bool _localBytes(VariableElement v, InstanceCreationExpression init) {
    final type = init.staticType, name = init.constructorName.name?.name;
    if (!v.isFinal ||
        _cells.containsKey(v) ||
        type is! InterfaceType ||
        type != v.type ||
        init.isConst ||
        type.isDartCoreList && !_indexedOnly(v)) {
      return false;
    }
    final args = init.argumentList.arguments;
    final bool booleans;
    if (type.isDartCoreList &&
        name == 'filled' &&
        sources._declared(type.typeArguments.single) == _Value.boolean &&
        args.length == 2 &&
        args.last is BooleanLiteral &&
        !(args.last as BooleanLiteral).value) {
      booleans = true;
    } else if (type.element.name == 'Uint8List' &&
        type.element.library.uri.isScheme('dart') &&
        type.element.library.uri.pathSegments.first == 'typed_data' &&
        (name == null || name == 'new') &&
        args.length == 1) {
      booleans = false;
    } else {
      return false;
    }
    final size = args.first as Expression;
    final intType = element.library.typeProvider.intType;
    final count = _as(_evaluated(size, intType), _Value.integer).word;
    _nonnegative(count);
    // Only length and indexed accesses can name this private storage.
    // The element type governs stores and never enters the trace plan.
    final base = _define(NewByteList(sources._byteList, count));
    _bind(v, _Typed(_Bytes(booleans: booleans), [base, count]));
    return true;
  }

  _Place _bytePlace(_Bytes kind, _Typed list, ValueId index) {
    final [base, count] = list.lanes;
    void check() {
      _nonnegative(index);
      _require(_define(IntLess(index, count)), .range, 'RangeError');
    }

    final types = element.library.typeProvider;
    final item = kind.booleans ? _Value.boolean : _Value.integer;
    return _Place(
      kind.booleans ? types.boolType : types.intType,
      () {
        check();
        return .of(item, _define(ReadByte(base, index)));
      },
      // The argument to []= is evaluated even if the call will fail.
      (value) {
        final word = _as(value, item).word;
        check();
        _define(WriteByte(base, index, word));
      },
    );
  }
}
