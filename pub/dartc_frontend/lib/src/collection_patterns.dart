part of '../dartc_frontend.dart';

/// The key and the pattern of each element. A rest element without a pattern
/// reads nothing.
Iterable<(_ReadKey, DartPattern?)> _elementKeys(
  Object parent,
  List<ListPatternElement> elements,
) sync* {
  final rest = elements.indexWhere((e) => e is RestPatternElement);
  for (final (i, e) in elements.indexed) {
    final after = elements.length - 1 - i;
    yield switch (e) {
      RestPatternElement(:final pattern) => (
        _readKey(parent, 'sublist()', argument: (i, after)),
        pattern,
      ),
      final item => (
        rest < 0 || i < rest
            ? _readKey(parent, '[]', argument: i)
            : _readKey(parent, 'tail[]', argument: after),
        item as DartPattern,
      ),
    };
  }
}

_ReadKey _entryKey(Object parent, MapPatternEntry entry, String member) =>
    _readKey(parent, member, argument: entry.key.computeConstantValue()?.value);

/// Patterns that read what a list or map holds.
extension on _Builder {
  void _matchList(
    _Matching m,
    ListPattern pattern,
    _Typed value,
    _ReadKey key,
  ) {
    final list = _narrowed(m, pattern, value, pattern.requiredType!);
    final elements = pattern.elements, type = pattern.requiredType!;
    final provider = library.typeProvider;
    _Typed call(String name, List<_Typed> args, DartType result) => _send(
      list,
      _message(name == 'length' ? .getter : .method, name),
      [for (final a in args) (name: null, value: a)],
      result,
    );
    final rest = elements.indexWhere((e) => e is RestPatternElement);
    final fixed = elements.length - (rest < 0 ? 0 : 1);
    ValueId? length;
    if (rest < 0 || fixed > 0) {
      length = _once(
        m,
        _readKey(key, 'length'),
        () => call('length', const [], provider.intType),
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
    for (final (i, (read, item)) in _elementKeys(key, elements).indexed) {
      if (item == null || item is WildcardPattern && item.type == null) {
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
              : provider.dynamicType,
        );
      });
      _matchPattern(m, item, element, read);
    }
  }

  /// Even a wildcard asks whether its key is present.
  void _matchMap(_Matching m, MapPattern pattern, _Typed value, _ReadKey key) {
    final map = _narrowed(m, pattern, value, pattern.requiredType!);
    final provider = library.typeProvider, system = library.typeSystem;
    final type = map.kind is _Instances
        ? (scope.resolve(
            pattern.requiredType!,
          ) as InterfaceType).typeArguments.last
        : provider.dynamicType;
    for (final e in pattern.elements.cast<MapPatternEntry>()) {
      final read = _entryKey(key, e, 'map[]');
      _Typed call(String name, DartType result) => _send(
        map,
        _message(.method, name),
        [(name: null, value: _expression(e.key))],
        result,
      );
      final item = _once(
        m,
        read,
        () => call('[]', system.leastUpperBound(type, provider.nullType)),
      );
      final absent = _isNull(item);
      if (absent != null) {
        final present = system.isNullable(type)
            ? _once(
                m,
                _entryKey(key, e, 'present'),
                () => _choose(
                  absent,
                  () => call('containsKey', provider.boolType),
                  () => _flag(true),
                ),
              ).word
            : _define(_isZero(absent));
        _pass(m, present);
      }
      _matchPattern(
        m,
        e.value,
        system.isNullable(type) ? item : _present(item, type),
        read,
      );
    }
  }
}
