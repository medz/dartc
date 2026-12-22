part of '../dartc_frontend.dart';

/// A list whose elements have exactly this declared type. Fixed, growable
/// and unmodifiable lists share one shape, so only an operation that can fail
/// for that reason reads the class tag.
final class const _ListOf(final InterfaceType type) implements _Kind {
  DartType get element => type.typeArguments.single;

  @override
  String get key => switch (_listOf(element)) {
    final inner? => 'list<${inner.key}>',
    null =>
      'list<${element.getDisplayString()}@${element.element?.library?.uri}>',
  };

  @override
  bool operator ==(Object other) => other is _ListOf && other.type == type;

  @override
  int get hashCode => type.hashCode;
}

_ListOf? _listOf(DartType? type) =>
    type is InterfaceType &&
        type.isDartCoreList &&
        type.nullabilitySuffix == .none &&
        const {
          _Value.integer,
          _Value.floating,
          _Value.boolean,
          _Value.string,
          _Value.instance,
          _Value.managed,
          _Value.object,
          _Value.dynamicValue,
          _Value.list,
          _Value.stringList,
        }.contains(_valueType(type.typeArguments.single))
    ? _ListOf(type)
    : null;

/// The fields of a list. Growth replaces the storage, which every alias sees.
/// Whatever reads a length can also read the fields before it. An append
/// loads the capacity apart from the length that the last one stored.
const _capacityField = 0, _storageField = 1, _lengthField = 2;

/// How the storage of a list holds an element. The collector may take any
/// word of traced storage for a reference, so raw scalars stay out of it.
enum _Elements() {
  references,
  words,
  bytes;

  Declaration get grow => (library: 'dartc:lists', name: 'grow.$name');
}

typedef _ListTags = ({
  int fixed,
  int growable,
  int unmodifiable,
  int references,
  int words,
});

extension on LibraryMir {
  /// Doubling keeps the copies of n additions below 2n words. One more
  /// element lets an empty list grow.
  MirFunction _growth(_Elements elements) {
    final f = _Builder(entry!, true, _request, this);
    f._current = f._block(1);
    final list = f._current.parameters.single;
    final old = f._define(ReadField(list, _capacityField));
    final wanted = f._define(IntAdd(f._define(IntAdd(old, old)), f._number(1)));
    final from = f._define(ReadField(list, _storageField, reference: true));
    final to = f._define(
      ExtendArray(
        switch (elements) {
          .references => _listTags.references,
          .words => _listTags.words,
          .bytes => _byteList,
        },
        from,
        old,
        wanted,
        bytes: elements == .bytes ? 1 : 8,
        reference: elements == .references,
      ),
    );
    f._define(WriteField(list, _capacityField, wanted));
    f._define(WriteField(list, _storageField, to, reference: true));
    f._exit(f._define(NullLiteral()));
    signatures?[elements.grow] = 1;
    return f._finish(
      elements.grow,
      signature: const CallSignature(references: {0}),
    );
  }
}

extension on _Builder {
  _Kind _elementKind(_ListOf list) => _precise(list.element);

  _Elements _elements(_ListOf list) => switch (_elementKind(list)) {
    _Value.integer || _Value.floating => .words,
    _Value.boolean => .bytes,
    _ => .references,
  };

  /// Storage of [length] elements, each zero, false or null.
  ValueId _newStorage(_Elements elements, ValueId length) =>
      _define(switch (elements) {
        .references => NewArray(
          sources._listTags.references,
          length,
          reference: true,
        ),
        .words => NewArray(sources._listTags.words, length, reference: false),
        .bytes => NewByteList(sources._byteList, length),
      });

  ValueId _load(_Elements elements, ValueId storage, ValueId index) => _define(
    elements == .bytes
        ? ReadByte(storage, index)
        : ReadElement(storage, index, reference: elements == .references),
  );

  void _store(_Elements elements, ValueId storage, ValueId index, ValueId v) =>
      _define(
        elements == .bytes
            ? WriteByte(storage, index, v)
            : WriteElement(
                storage,
                index,
                v,
                reference: elements == .references,
              ),
      );

  ValueId _newList(int tag, ValueId length, ValueId storage) {
    sources.layouts[tag] = (strong: const [_storageField], weak: null);
    final list = _define(NewInstance(tag, 3, storage: .heap));
    _define(WriteField(list, _lengthField, length));
    _define(WriteField(list, _capacityField, length));
    _define(WriteField(list, _storageField, storage, reference: true));
    return list;
  }

  /// Runs [body] for each index below [count]. No variable changes in it.
  void _eachIndex(ValueId count, void Function(ValueId) body) {
    final head = _block(1), step = _block(), done = _block();
    final i = head.parameters.single;
    _current.end = Jump(Edge(head.id, [_number(0)]));
    _current = head;
    head.end = Branch(_define(IntLess(i, count)), Edge(step.id), Edge(done.id));
    _current = step;
    body(i);
    _current.end = Jump(Edge(head.id, [_define(IntAdd(i, _number(1)))]));
    _current = done;
  }

  _Kind? _listCreation(InstanceCreationExpression node) =>
      _inspects && node.constructorName.element?.library.isDartCore == true
      ? _listOf(node.staticType)
      : null;

  _Kind? _listKind(Expression node) {
    if (!_inspects) return null;
    switch (node) {
      case ListLiteral() when !node.isConst:
        return _listOf(node.staticType);
      case InstanceCreationExpression() when !node.isConst:
        return _listCreation(node);
      // The exact element type is known, so a cast that passes changes nothing.
      case AsExpression(:final expression):
        if (_kind(expression) case final _ListOf list) return list;
      case IndexExpression(target: final target?):
        if (_kind(target) case final _ListOf list) return _elementKind(list);
      case MethodInvocation(
        target: final target?,
        methodName: SimpleIdentifier(name: 'removeLast'),
      ):
        if (_kind(target) case final _ListOf list) return _elementKind(list);
      default:
        break;
    }
    return null;
  }

  /// A list the program declares. A library's own lists, such as those of an
  /// Invocation, and the arguments of the command have other layouts.
  _Kind? _declaredList(Expression node) {
    final member = switch (node) {
      Identifier(:final element) ||
      PropertyAccess(propertyName: Identifier(:final element)) ||
      MethodInvocation(methodName: Identifier(:final element)) => element,
      MethodReferenceExpression(:final element) => element,
      _ => null,
    };
    if (_inspects && member?.library?.isInSdk != true) {
      return _listOf(node.staticType);
    }
    final value = _valueType(node.staticType);
    return value == _Value.list ? null : value;
  }

  ValueId? _listExpression(Expression node) {
    switch (node) {
      case ListLiteral():
        if (_kind(node) case final _ListOf list) return _literalOf(list, node);
      case InstanceCreationExpression(:final argumentList):
        if (_kind(node) case final _ListOf list) {
          return _createList(
            list,
            node.constructorName.name?.name,
            argumentList,
          );
        }
      case PrefixedIdentifier(
                prefix: final Expression source,
                identifier: final member,
              ) ||
              PropertyAccess(target: final source?, propertyName: final member)
          when _kind(source) is _ListOf:
        final test = switch (member.name) {
          'length' => null,
          'isEmpty' => true,
          'isNotEmpty' => false,
          _ => throw const _OutsideSlice(),
        };
        final n = _define(ReadField(_expression(source), _lengthField));
        if (test == null) return n;
        final zero = _number(0);
        return _define(test ? WordEquals(n, zero) : IntLess(zero, n));
      // [Lists are equal only to themselves](https://github.com/medz/dartc/blob/e20eb0e9/src/sdk/std/lib/core/list.dart#L897-L906).
      case BinaryExpression(
            :final leftOperand,
            :final rightOperand,
            :final operator,
          )
          when const {'==', '!='}.contains(operator.lexeme) &&
              _kind(leftOperand) is _ListOf &&
              _kind(rightOperand) is _ListOf:
        final same = WordEquals(
          _expression(leftOperand),
          _expression(rightOperand),
        );
        return _define(operator.lexeme == '==' ? same : _not(same));
      case MethodInvocation(
            target: final source?,
            :final methodName,
            :final argumentList,
          )
          when _kind(source) is _ListOf:
        if (node.isCascaded) throw const _OutsideSlice();
        final list = _kind(source) as _ListOf;
        final receiver = _expression(source);
        switch ((methodName.name, argumentList.arguments)) {
          case ('add', [final Expression value]):
            _append(list, receiver, _elementValue(list, value).checked);
            return _define(NullLiteral());
          case ('removeLast', []):
            return _removeLast(list, receiver);
          default:
            throw const _OutsideSlice();
        }
      default:
        return _elementExpression(node);
    }
    return null;
  }

  ValueId? _elementExpression(Expression node) {
    switch (node) {
      case IndexExpression(target: final source?, :final index):
        if (_kind(source) case final _ListOf list) {
          final receiver = _expression(source);
          return _readElement(list, receiver, _listIndex(index));
        }
      case AssignmentExpression(
            leftHandSide: IndexExpression(target: final source?, :final index),
            :final rightHandSide,
            :final operator,
          )
          when _kind(source) is _ListOf:
        final list = _kind(source) as _ListOf;
        final receiver = _expression(source), at = _listIndex(index);
        if (operator.lexeme != '=') {
          return _updateElement(list, receiver, at, operator.lexeme, node);
        }
        final (:result, :checked) = _elementValue(list, rightHandSide);
        _modifiable(receiver);
        _inList(receiver, at);
        _storeElement(list, receiver, at, checked);
        return result;
      case PostfixExpression(
                operand: IndexExpression(target: final source?, :final index),
                :final operator,
              ) ||
              PrefixExpression(
                operand: IndexExpression(target: final source?, :final index),
                :final operator,
              )
          when const {'++', '--'}.contains(operator.lexeme) &&
              _kind(source) is _ListOf:
        final list = _kind(source) as _ListOf;
        final receiver = _expression(source), at = _listIndex(index);
        return _updateElement(list, receiver, at, operator.lexeme, node);
      default:
        break;
    }
    return null;
  }

  ValueId _listIndex(Expression index) =>
      _evaluated(index, element.library.typeProvider.intType).value;

  /// The value of the expression and the word an element holds. Storing
  /// through a wider static element type is a covariant write (#226).
  ({ValueId result, ValueId checked}) _elementValue(
    _ListOf list,
    Expression value,
  ) {
    if (!element.library.typeSystem.isAssignableTo(
      value.staticType!,
      list.element,
    )) {
      throw const _OutsideSlice();
    }
    final (:result, checked: arg) = _incoming(value, list.element);
    return (
      result: result,
      checked: _convert(arg.value, arg.kind, _elementKind(list)),
    );
  }

  /// [Indices](https://github.com/medz/dartc/blob/e20eb0e9/src/sdk/std/lib/core/list.dart#L370-L382)
  /// run from zero to below the length.
  void _inList(ValueId list, ValueId index) => _require(
    _define(IntBelow(index, _define(ReadField(list, _lengthField)))),
    .range,
    'RangeError',
    cold: true,
  );

  ValueId _readElement(_ListOf list, ValueId receiver, ValueId index) {
    _inList(receiver, index);
    return _load(_elements(list), _elementsOf(receiver), index);
  }

  ValueId _elementsOf(ValueId list) =>
      _define(ReadField(list, _storageField, reference: true));

  void _storeElement(
    _ListOf list,
    ValueId receiver,
    ValueId index,
    ValueId value,
  ) => _store(_elements(list), _elementsOf(receiver), index, value);

  ValueId _updateElement(
    _ListOf list,
    ValueId receiver,
    ValueId index,
    String op,
    Expression node,
  ) {
    if (_elementKind(list) != _Value.integer) throw const _OutsideSlice();
    final old = _readElement(list, receiver, index);
    final rhs = node is AssignmentExpression ? node.rightHandSide : null;
    if (rhs != null && _kind(rhs) != _Value.integer) {
      throw const _OutsideSlice();
    }
    final value = _integerOp(
      switch (op) {
        '++' => '+',
        '--' => '-',
        _ => op.substring(0, op.length - 1),
      },
      old,
      rhs == null ? _number(1) : _expression(rhs),
    );
    // The right operand may have changed the length.
    _modifiable(receiver);
    _inList(receiver, index);
    _storeElement(list, receiver, index, value);
    return node is PostfixExpression ? old : value;
  }

  void _modifiable(ValueId list) {
    final tag = _define(ClassTag(list));
    _require(
      _define(_not(WordEquals(tag, _number(sources._listTags.unmodifiable)))),
      .unsupported,
      'UnsupportedError',
      cold: true,
    );
  }

  void _growable(ValueId list) => _require(
    _define(
      WordEquals(_define(ClassTag(list)), _number(sources._listTags.growable)),
    ),
    .unsupported,
    'UnsupportedError',
    cold: true,
  );

  void _append(_ListOf list, ValueId receiver, ValueId value) {
    _growable(receiver);
    final elements = _elements(list);
    final n = _define(ReadField(receiver, _lengthField));
    final full = _block(), ready = _block();
    _current.end = Branch(
      _define(WordEquals(n, _define(ReadField(receiver, _capacityField)))),
      Edge(full.id),
      Edge(ready.id),
    );
    _current = full..cold = true;
    sources._listGrowth.add(elements);
    _define(
      StaticCall(elements.grow, [
        receiver,
      ], signature: const CallSignature(references: {0})),
    );
    full.end = Jump(Edge(ready.id));
    _current = ready;
    _storeElement(list, receiver, n, value);
    _define(WriteField(receiver, _lengthField, _define(IntAdd(n, _number(1)))));
  }

  /// The vacated slot of a traced list must not keep its element alive.
  ValueId _removeLast(_ListOf list, ValueId receiver) {
    _growable(receiver);
    final last = _define(
      IntSubtract(_define(ReadField(receiver, _lengthField)), _number(1)),
    );
    final value = _readElement(list, receiver, last);
    if (_elements(list) == .references) {
      _define(
        WriteElement(
          _elementsOf(receiver),
          last,
          _define(NullLiteral()),
          reference: false,
        ),
      );
    }
    _define(WriteField(receiver, _lengthField, last));
    return value;
  }

  ValueId _literalOf(_ListOf list, ListLiteral node) {
    final words = [
      for (final item in node.elements)
        item is Expression
            ? _elementValue(list, item).checked
            : throw const _OutsideSlice(),
    ];
    final n = _number(words.length);
    // No index is valid in an empty list, so nothing reads its storage.
    if (words.isEmpty) {
      return _newList(sources._listTags.growable, n, _define(NullLiteral()));
    }
    final elements = _elements(list), storage = _newStorage(elements, n);
    for (final (i, word) in words.indexed) {
      _store(elements, storage, _number(i), word);
    }
    return _newList(sources._listTags.growable, n, storage);
  }

  ValueId _createList(_ListOf list, String? name, ArgumentList arguments) {
    final tags = sources._listTags;
    var growable = false;
    final positional = <Expression>[];
    for (final a in arguments.arguments) {
      if (a case NamedArgument(argumentExpression: BooleanLiteral(:final value))
          when a.name.lexeme == 'growable') {
        growable = value;
      } else if (a is Expression) {
        positional.add(a);
      } else {
        throw const _OutsideSlice();
      }
    }
    final tag = growable ? tags.growable : tags.fixed;
    final elements = _elements(list);
    switch ((name, positional)) {
      case ('empty', []):
        return _newList(tag, _number(0), _define(NullLiteral()));
      case ('filled', [final length, final fill]):
        final n = _listIndex(length);
        final word = _elementValue(list, fill).checked;
        final zero = _current.definitions.any(
          (d) =>
              d.$1 == word &&
              (d.$2 is NullLiteral ||
                  d.$2 is IntLiteral && (d.$2 as IntLiteral).value == 0),
        );
        _nonnegative(n);
        final storage = _newStorage(elements, n);
        if (!zero) {
          _eachIndex(n, (i) => _store(elements, storage, i, word));
        }
        return _newList(tag, n, storage);
      case ('unmodifiable', [final source]) when _kind(source) == list:
        final from = _expression(source);
        final n = _define(ReadField(from, _lengthField));
        final old = _elementsOf(from), storage = _newStorage(elements, n);
        _eachIndex(
          n,
          (i) => _store(elements, storage, i, _load(elements, old, i)),
        );
        return _newList(tags.unmodifiable, n, storage);
      default:
        throw const _OutsideSlice();
    }
  }
}
