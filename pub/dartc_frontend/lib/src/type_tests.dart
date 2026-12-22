part of '../dartc_frontend.dart';

/// A type witnessed by a value constructor. Tags are local to this compilation.
typedef _Witness = ({DartType type, int tag, bool freshList});

/// A word is either a type tag, or a borrowed address holding the tag followed
/// by the list length or record fields. Narrowing preserves that representation.
final class _Shapes(final List<_Witness> choices, {required final bool boxed})
    implements _Kind {
  @override
  String get key =>
      'types${boxed ? '&' : ''}[${choices.map((c) => c.tag).join(',')}]';

  _Shapes union(_Shapes other) => _Shapes(
    ({...choices, ...other.choices}.toList())
      ..sort((a, b) => a.tag.compareTo(b.tag)),
    boxed: boxed || other.boxed,
  );
}

extension on _Builder {
  _Shapes _shape(DartType type, {required bool boxed, bool freshList = false}) {
    type = type.extensionTypeErasure;
    final tags = sources._typeTags;
    return _Shapes([
      (
        type: type,
        tag: tags.putIfAbsent((type, freshList), () => tags.length),
        freshList: freshList,
      ),
    ], boxed: boxed);
  }

  _Shapes _listShape(ListLiteral node) => _shape(
    node.staticType!,
    boxed: !node.isConst || node.elements.isNotEmpty,
    freshList: !node.isConst,
  );

  _Shapes? _shapes(Expression node, _Kind? kind) => switch (kind) {
    final _Shapes shapes => shapes,
    final _ListOf list => _shape(list.type, boxed: true, freshList: true),
    _Value.nullValue => _shape(
      element.library.typeProvider.nullType,
      boxed: false,
    ),
    _Value.record when _recordWidth(node.staticType) != 0 => _shape(
      node.staticType!,
      boxed: true,
    ),
    _ => null,
  };

  _Kind? _conditionalKind(Expression yes, Expression no) {
    if (_neverCompletes(yes)) return _kind(no);
    if (_neverCompletes(no)) return _kind(yes);
    final a = _kind(yes), b = _kind(no);
    if (a is _Shapes ||
        b is _Shapes ||
        a is _ListOf && b is _ListOf && a != b ||
        a == _Value.record ||
        b == _Value.record) {
      final left = _shapes(yes, a), right = _shapes(no, b);
      if (left != null && right != null) return left.union(right);
    }
    return _joinValues(a, b);
  }

  ValueId _conditional(ConditionalExpression node) {
    final kind = _kind(node);
    final abrupt =
        _neverCompletes(node.thenExpression) ||
        _neverCompletes(node.elseExpression);
    if (kind != _Value.integer &&
        kind != _Value.managed &&
        !(executable && _representable(kind)) &&
        kind is! _Shapes &&
        kind is! _Instances &&
        kind is! _Functions &&
        kind is! _ListOf &&
        !(abrupt && kind != null) &&
        !_neverCompletes(node)) {
      throw const _OutsideSlice();
    }
    return _arms(
      _condition(node.condition),
      () => _joined(node.thenExpression, kind),
      () => _joined(node.elseExpression, kind),
      _modified(node),
    );
  }

  /// Conditional branches and the possible targets of a call agree on
  /// one result representation before either arm is emitted.
  _Kind? _joinValues(_Kind? a, _Kind? b) =>
      _joinKinds(a, b) ??
      (executable && _representable(a) && _representable(b)
          ? _Value.managed
          : null);

  _Shapes _narrow(_Shapes shapes, DartType target) => _Shapes([
    for (final c in shapes.choices)
      if (element.library.typeSystem.isSubtypeOf(
        c.type,
        target.extensionTypeErasure,
      ))
        c,
  ], boxed: shapes.boxed);

  ValueId _bundle(ValueId tag, List<ValueId> fields) {
    final area = _define(NewCells(1 + fields.length));
    _define(WriteCell(area, 0, tag));
    for (final (i, field) in fields.indexed) {
      _define(WriteCell(area, i + 1, field));
    }
    return area;
  }

  ValueId _represented(Expression node, ValueId value, _Kind result) {
    if (result is! _Shapes) return value;
    final kind = _kind(node);
    // A bundle holds a fixed length, which a list can change through any alias.
    if (kind is _ListOf) throw const _OutsideSlice();
    if (kind is _Shapes) {
      if (kind.boxed || !result.boxed) return value;
      return _bundle(value, [_define(IntLiteral(0))]);
    }
    final shape = _shapes(node, kind) ?? (throw const _OutsideSlice());
    final tag = _define(IntLiteral(shape.choices.single.tag));
    if (!result.boxed) return tag;
    return _bundle(
      tag,
      kind == _Value.record
          ? [
              for (var i = 0; i < _recordWidth(node.staticType); i++)
                _define(ProjectRecord(value, i)),
            ]
          : [_define(IntLiteral(0))],
    );
  }

  ValueId _listLiteral(ListLiteral list) {
    final type = list.staticType as InterfaceType;
    for (final item in list.elements) {
      if (item is! Expression ||
          !element.library.typeSystem.isSubtypeOf(
            item.staticType!,
            type.typeArguments.single,
          )) {
        throw const _OutsideSlice();
      }
      // Evaluating a literal element can call or throw even if only the list's
      // type and length are observed. Scalar literals themselves have no effects.
      if (item is! IntegerLiteral &&
          item is! SimpleStringLiteral &&
          item is! BooleanLiteral &&
          item is! DoubleLiteral &&
          item is! ast.NullLiteral) {
        _expression(item);
      }
    }
    final shape = _listShape(list);
    final tag = _define(IntLiteral(shape.choices.single.tag));
    return shape.boxed
        ? _bundle(tag, [_define(IntLiteral(list.elements.length))])
        : tag;
  }

  ValueId _matches(_Shapes shapes, ValueId value, Set<int> accepted) =>
      _matchTags(
        [for (final choice in shapes.choices) choice.tag],
        () => shapes.boxed ? _define(ReadCell(value, 0)) : value,
        accepted,
      );

  ValueId _matchTags(
    List<int> tags,
    ValueId Function() readTag,
    Set<int> accepted,
  ) {
    if (accepted.isEmpty || accepted.length == tags.length) {
      return _define(IntLiteral(accepted.isEmpty ? 0 : 1));
    }
    if (accepted.length == 1) {
      return _define(
        WordEquals(readTag(), _define(IntLiteral(accepted.single))),
      );
    }
    return _selectByTag(tags.length, readTag, (i) => tags[i], (lo, hi) {
      final yes = accepted.contains(tags[lo]);
      if (tags.getRange(lo + 1, hi).any((t) => accepted.contains(t) != yes)) {
        return null;
      }
      return _define(IntLiteral(yes ? 1 : 0));
    });
  }

  ValueId _typeOperation(
    Expression operand,
    DartType target, {
    bool inverted = false,
    bool cast = false,
  }) {
    if (_kind(operand) case final _Instances instances when !cast) {
      final value = _expression(operand);
      final test = element.library.typeSystem.isSubtypeOf;
      final types = instances.classes;
      ValueId matches() => _matchTags(
        [for (final c in types) c.tag],
        () => _define(ClassTag(value)),
        {
          for (final c in types)
            if (test(c.element.thisType, target.extensionTypeErasure) !=
                inverted)
              c.tag,
        },
      );
      if (!instances.nullable) return matches();
      final nullable =
          test(
            element.library.typeProvider.nullType,
            target.extensionTypeErasure,
          ) !=
          inverted;
      return _choose(
        _define(IsNull(value)),
        () => _define(IntLiteral(nullable ? 1 : 0)),
        matches,
      );
    }
    final shapes =
        _shapes(operand, _kind(operand)) ?? (throw const _OutsideSlice());
    final original = _expression(operand);
    // The one type of such a list decides the test without reading a tag.
    final value = _kind(operand) is _ListOf
        ? original
        : _represented(operand, original, shapes);
    final accepted = {
      for (final c in shapes.choices)
        if (element.library.typeSystem.isSubtypeOf(
              c.type,
              target.extensionTypeErasure,
            ) !=
            inverted)
          c.tag,
    };
    if (!cast) return _matches(shapes, value, accepted);
    if (accepted.length == shapes.choices.length) return value;
    Never failure() => _raise(_ExceptionKind.typeError, _define(IntLiteral(0)));
    if (accepted.isEmpty) failure();
    return _choose(_matches(shapes, value, accepted), () => value, failure);
  }

  bool _listLength(Expression receiver, SimpleIdentifier member) {
    final type = receiver.staticType;
    if (type is! InterfaceType ||
        !(type.isDartCoreList || type.isDartCoreIterable) ||
        member.name != 'length') {
      return false;
    }
    final kind = _kind(receiver);
    return (kind is _Shapes || kind == _Value.stringList) &&
        member.element is GetterElement &&
        member.element!.baseElement == type.element.getGetter('length');
  }

  bool _assignable(DartType type, _Kind actual) {
    bool fits(DartType own) =>
        element.library.typeSystem.isSubtypeOf(own, type);
    if (actual is _WeakHandle) return actual.type == type;
    if (actual is _ListOf) return fits(actual.type);
    if (actual is _Shapes) return actual.choices.every((c) => fits(c.type));
    final formal = _valueType(type);
    if (actual is _Functions) {
      if (type is DynamicType ||
          type.isDartCoreFunction ||
          type.isDartCoreObject) {
        return true;
      }
      return type is FunctionType &&
          actual.targets.every((t) => fits(t.element.type));
    }
    if (formal == actual) {
      return formal != _Value.function && formal != _Value.instance;
    }
    if (formal == _Value.managed) {
      if (actual == _Value.nullValue) return type.nullabilitySuffix != .none;
      return type.isDartCoreNum &&
              (actual == _Value.integer || actual == _Value.floating) ||
          type.isDartCoreInt && actual == _Value.integer ||
          type.isDartCoreDouble && actual == _Value.floating ||
          type.isDartCoreString && actual == _Value.string ||
          type.isDartCoreBool && actual == _Value.boolean;
    }
    if (executable &&
        (formal == _Value.dynamicValue || formal == _Value.object) &&
        (actual == _Value.managed || actual == _Value.string)) {
      return true;
    }
    if (formal == _Value.dynamicValue) {
      return actual is _Instances ||
          actual is _Invocation ||
          const {
            _Value.integer,
            _Value.floating,
            _Value.boolean,
            _Value.symbol,
            _Value.nullValue,
          }.contains(actual);
    }
    if (formal == _Value.instance && actual == _Value.nullValue) {
      return type.nullabilitySuffix != .none;
    }
    if (formal == _Value.instance && actual is _Instances) {
      if (actual.nullable && type.nullabilitySuffix == .none) return false;
      final bound = (type as InterfaceType).element;
      return actual.classes.every(
        (c) =>
            c.element == bound ||
            c.element.allSupertypes.any((s) => s.element == bound),
      );
    }
    if (actual == _Value.nullValue && type.nullabilitySuffix == .none) {
      return false;
    }
    return switch (formal) {
      _Value.invocation => actual is _Invocation,
      _Value.object =>
        actual is _Instances &&
                (!actual.nullable || type.nullabilitySuffix != .none) ||
            actual is _Invocation ||
            const {
              _Value.integer,
              _Value.floating,
              _Value.string,
              _Value.boolean,
              _Value.nullValue,
            }.contains(actual),
      _Value.callback => actual == _Value.nullValue,
      _ => false,
    };
  }

  ValueId _projectRecord(Expression target, String name) {
    final type = target.staticType as RecordType;
    if (_recordWidth(type) == 0 && _kind(target) is! _Shapes) {
      throw const _OutsideSlice();
    }
    final count = type.positionalFields.length;
    ValueId field(int i) {
      final value = _expression(target);
      if (_kind(target) is _Shapes) return _define(ReadCell(value, i + 1));
      return _define(ProjectRecord(value, i));
    }

    if (name.startsWith(r'$')) {
      final n = int.tryParse(name.substring(1));
      if (n != null && n > 0 && n <= count && name == '\$$n') {
        return field(n - 1);
      }
    }
    // The resolved record type keeps its named fields in name order.
    final fields = type.namedFields;
    var lo = 0, hi = fields.length;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      final order = fields[mid].name.compareTo(name);
      if (order == 0) {
        return field(count + mid);
      }
      if (order < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    throw const _OutsideSlice();
  }

  ValueId _lengthOf(Expression receiver) {
    final kind = _kind(receiver), value = _expression(receiver);
    if (kind is _Shapes) {
      return _define(kind.boxed ? ReadCell(value, 1) : IntLiteral(0));
    }
    if (kind != _Value.stringList) throw const _OutsideSlice();
    return _define(ListLength(value));
  }
}
