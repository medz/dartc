part of '../dartc_translation.dart';

extension on Source {
  /// The key and the pattern of each element. A rest element without a pattern
  /// reads nothing.
  Iterable<(_ReadKey, Node)> elementKeys(
    Object parent,
    List<Node> elements,
  ) sync* {
    final rest = elements.indexWhere((e) => kind(e) == .restPattern);
    for (final (i, e) in elements.indexed) {
      final after = elements.length - 1 - i;
      yield i == rest
          ? (_readKey(parent, 'sublist()', argument: (i, after)), left(e))
          : (
              rest < 0 || i < rest
                  ? _readKey(parent, '[]', argument: i)
                  : _readKey(parent, 'tail[]', argument: after),
              e,
            );
    }
  }

  _ReadKey entryKey(Object parent, Node entry, String member) =>
      _readKey(parent, member, argument: constantOr(left(entry)));
}

/// Patterns that read what a list or map holds.
extension on _Builder {
  void _matchList(_Matching m, Node pattern, _Typed value, _ReadKey key) {
    final type = model.listType(source.arguments(pattern).single);
    final list = _narrowed(m, pattern, value, type);
    final elements = source.all(source.tree.rightPlace(pattern));
    _Typed call(String name, List<_Typed> args, DartType result) => _send(
      list,
      _message(name == 'length' ? .getter : .method, name),
      [for (final a in args) (name: null, value: a)],
      result,
    );
    final rest = elements.indexWhere((e) => source.kind(e) == .restPattern);
    final fixed = elements.length - (rest < 0 ? 0 : 1);
    ValueId? length;
    if (rest < 0 || fixed > 0) {
      length = _once(
        m,
        _readKey(key, 'length'),
        () => call('length', const [], model.intType),
      ).word;
      final count = _literal(fixed);
      _pass(
        m,
        _define(
          rest >= 0
              ? _not(IntLess(length, count))
              : fixed > 0
              ? WordEquals(length, count)
              : _not(IntLess(count, length)),
        ),
      );
    }
    for (final (i, (read, item)) in source.elementKeys(key, elements).indexed) {
      if (item.isNone ||
          source.isWildcard(item) && source.writtenType(item).isNone) {
        continue;
      }
      final element = _once(m, read, () {
        _Typed fromEnd(int count) => count == 0
            ? _integer(length!)
            : _integer(_define(IntSubtract(length!, _literal(count))));
        if (i == rest) {
          return call('sublist', [
            _number(i),
            if (i < fixed) fromEnd(fixed - i),
          ], type);
        }
        return call(
          '[]',
          [rest < 0 || i < rest ? _number(i) : fromEnd(elements.length - i)],
          list.kind is _Instances
              ? (scope.resolve(type) as InterfaceType).typeArguments.single
              : model.dynamicType,
        );
      });
      _matchPattern(m, item, element, read);
    }
  }

  /// Even a wildcard asks whether its key is present.
  void _matchMap(_Matching m, Node pattern, _Typed value, _ReadKey key) {
    final [keyType, valueType] = source.arguments(pattern);
    final map = _narrowed(m, pattern, value, model.mapType(keyType, valueType));
    final type = map.kind is _Instances
        ? scope.resolve(valueType)
        : model.dynamicType;
    for (final e in source.all(source.tree.rightPlace(pattern))) {
      final read = source.entryKey(key, e, 'map[]');
      _Typed call(String name, DartType result) => _send(
        map,
        _message(.method, name),
        [(name: null, value: _expression(source.left(e)))],
        result,
      );
      final item = _once(
        m,
        read,
        () => call('[]', model.leastUpperBound(type, model.nullType)),
      );
      final absent = _isNull(item);
      if (absent != null) {
        final present = model.isNullable(type)
            ? _once(
                m,
                source.entryKey(key, e, 'present'),
                () => _choose(
                  absent,
                  () => call('containsKey', model.boolType),
                  () => _flag(true),
                ),
              ).word
            : _define(_isZero(absent));
        _pass(m, present);
      }
      _matchPattern(
        m,
        source.right(e),
        model.isNullable(type) ? item : _present(item, type),
        read,
      );
    }
  }
}
