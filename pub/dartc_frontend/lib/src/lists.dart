part of '../dartc_frontend.dart';

/// A list whose elements have exactly this declared type. Fixed, growable
/// and unmodifiable lists share one shape, so only an operation that can fail
/// for that reason reads the class tag.
final class const _ListOf(final InterfaceType type, final _Kind item)
    implements _Kind {
  DartType get element => type.typeArguments.single;

  @override
  List<Lane> get lanes => const [.pointer];

  @override
  String get key => switch (item) {
    _ListOf() => 'list<${item.key}>',
    _ => 'list<${element.getDisplayString()}@${element.element?.library?.uri}>',
  };

  @override
  bool operator ==(Object other) => other is _ListOf && other.type == type;

  @override
  int get hashCode => type.hashCode;
}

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
    final f = _Builder(entry!, this);
    f._current = f._block(1);
    final list = f._current.parameters.single;
    final old = f._define(ReadField(list, _capacityField));
    final wanted = f._define(
      IntAdd(f._define(IntAdd(old, old)), f._literal(1)),
    );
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
    f._exit(f._null);
    signatures?[elements.grow] = 1;
    return f._finish(
      elements.grow,
      signature: const CallSignature(references: {0}),
    );
  }
}

extension on _Builder {
  /// How the storage holds an element. A number that needs two lanes is one
  /// general word there.
  _Kind _stored(_ListOf list) =>
      list.item is _Numbers ? _Value.managed : list.item;

  _Elements _elements(_ListOf list) => switch (_stored(list)) {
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
    _current.end = Jump(Edge(head.id, [_literal(0)]));
    _current = head;
    head.end = Branch(_define(IntLess(i, count)), Edge(step.id), Edge(done.id));
    _current = step;
    body(i);
    _current.end = Jump(Edge(head.id, [_define(IntAdd(i, _literal(1)))]));
    _current = done;
  }

  _Typed? _listProperty(_ListOf list, ValueId receiver, String name) {
    ValueId count() => _define(ReadField(receiver, _lengthField));
    return switch (name) {
      'length' => _integer(count()),
      'isEmpty' => _boolean(_define(_isZero(count()))),
      'isNotEmpty' => _boolean(_define(IntLess(_literal(0), count()))),
      _ => null,
    };
  }

  _Typed? _listCall(
    _ListOf list,
    ValueId receiver,
    String name,
    List<_Argument> args,
  ) {
    switch ((name, args)) {
      case ('add', [(name: null, :final value)]):
        _append(list, receiver, _elementWord(list, value));
        return _null;
      case ('removeLast', []):
        return _removeLast(list, receiver);
      default:
        return null;
    }
  }

  /// [value] as the storage of [list] holds it, checked against the exact
  /// element type.
  ValueId _elementWord(_ListOf list, _Typed value) =>
      _as(_as(_checked(list.element, value), list.item), _stored(list)).word;

  /// [Indices](https://github.com/medz/dartc/blob/e20eb0e9/src/sdk/std/lib/core/list.dart#L370-L382)
  /// run from zero to below the length.
  void _inList(ValueId list, ValueId index) => _require(
    _define(IntBelow(index, _define(ReadField(list, _lengthField)))),
    .range,
    'RangeError',
    cold: true,
  );

  _Typed _readElement(_ListOf list, ValueId receiver, ValueId index) {
    _inList(receiver, index);
    final word = _load(_elements(list), _elementsOf(receiver), index);
    return _as(.of(_stored(list), word), list.item);
  }

  ValueId _elementsOf(ValueId list) =>
      _define(ReadField(list, _storageField, reference: true));

  void _writeElement(
    _ListOf list,
    ValueId receiver,
    ValueId index,
    _Typed value,
  ) {
    final word = _elementWord(list, value);
    _modifiable(receiver);
    _inList(receiver, index);
    _store(_elements(list), _elementsOf(receiver), index, word);
  }

  void _modifiable(ValueId list) {
    final tag = _define(ClassTag(list));
    _require(
      _define(_not(WordEquals(tag, _literal(sources._listTags.unmodifiable)))),
      .unsupported,
      'UnsupportedError',
      cold: true,
    );
  }

  void _growable(ValueId list) => _require(
    _define(
      WordEquals(_define(ClassTag(list)), _literal(sources._listTags.growable)),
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
    _store(elements, _elementsOf(receiver), n, value);
    _define(
      WriteField(receiver, _lengthField, _define(IntAdd(n, _literal(1)))),
    );
  }

  /// The vacated slot of a traced list must not keep its element alive.
  _Typed _removeLast(_ListOf list, ValueId receiver) {
    _growable(receiver);
    final last = _define(
      IntSubtract(_define(ReadField(receiver, _lengthField)), _literal(1)),
    );
    final value = _readElement(list, receiver, last);
    if (_elements(list) == .references) {
      _define(
        WriteElement(_elementsOf(receiver), last, _null.word, reference: false),
      );
    }
    _define(WriteField(receiver, _lengthField, last));
    return value;
  }

  /// A list in a library or a constant one shows only its type and length.
  _Typed _listLiteral(ListLiteral node) {
    final kind = node.isConst ? null : sources._declared(node.staticType);
    final type = (node.staticType as InterfaceType).typeArguments.single;
    final words = <ValueId>[];
    for (final item in node.elements) {
      if (item is! Expression) throw const _OutsideSlice();
      final value = _evaluated(item, type);
      if (kind is _ListOf) words.add(_elementWord(kind, value));
    }
    final n = _literal(node.elements.length);
    if (kind is! _ListOf) {
      final shape = _shape(node.staticType!, freshList: !node.isConst);
      return _bundle(shape, shape.choices.single.tag, [n]);
    }
    // No index is valid in an empty list, so nothing reads its storage.
    if (words.isEmpty) {
      return .of(kind, _newList(sources._listTags.growable, n, _null.word));
    }
    final elements = _elements(kind);
    final storage = _newStorage(elements, n);
    for (final (i, word) in words.indexed) {
      _store(elements, storage, _literal(i), word);
    }
    return .of(kind, _newList(sources._listTags.growable, n, storage));
  }

  _Typed _createList(_ListOf list, String? name, ArgumentList arguments) {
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
        return .of(list, _newList(tag, _literal(0), _null.word));
      case ('filled', [final length, final fill]):
        final intType = element.library.typeProvider.intType;
        final n = _as(_evaluated(length, intType), _Value.integer).word;
        final word = _elementWord(list, _evaluated(fill, list.element));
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
        return .of(list, _newList(tag, n, storage));
      case ('unmodifiable', [final argument]):
        final source = _expression(argument);
        if (source.kind != list) throw const _OutsideSlice();
        final from = source.word;
        final n = _define(ReadField(from, _lengthField));
        final old = _elementsOf(from), storage = _newStorage(elements, n);
        _eachIndex(
          n,
          (i) => _store(elements, storage, i, _load(elements, old, i)),
        );
        return .of(list, _newList(tags.unmodifiable, n, storage));
      default:
        throw const _OutsideSlice();
    }
  }
}
