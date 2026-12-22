part of '../dartc_frontend.dart';

/// A `Suspended` of `primitives.dart`: the call of a body that has not begun
/// or has stopped.
final class _Suspended(final InterfaceType type) implements _Kind {
  @override
  List<Lane> get lanes => const [.pointer];

  @override
  late final String key = _typeKey(type);

  @override
  bool operator ==(Object other) => other is _Suspended && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// The functions that a function with `sync*` becomes, besides the one that
/// its callers know. That one gives an iterable with the call of [start],
/// which makes a call of [body] for each iterator.
/// [Generators](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12785-L12828)
enum _Part() {
  start,
  body,
}

extension on _Builder {
  _Typed _resume(_Suspended kind, ValueId activation, _Typed passed) {
    final [argument, answer] = kind.type.typeArguments;
    final result = _declared(answer)!, given = _declared(argument)!;
    final call = Invoke(_define(ReadField(activation, 0)), [
      activation,
      _as(passed, given).word,
    ], signature: .lanes(const [.pointer, .pointer], result.lanes));
    return .of(result, _called(call));
  }

  /// The call of the [part] of this function that [arguments] are for.
  _Typed _activate(
    _Part part,
    Declaration id,
    List<_Typed> arguments,
    _Suspended kind,
  ) {
    final Declaration target = (
      library: id.library,
      name: '${id.name}.${part.name}',
    );
    final kinds = [for (final a in arguments) a.kind];
    sources._parts[target] = part;
    sources._enqueue(target, routine, [
      ...kinds,
      _declared(kind.type.typeArguments.first)!,
    ], origin);
    final lanes = [for (final a in arguments) ...a.lanes];
    final tag = sources._activationTags[target] ??= sources._tag(heap: true);
    return .of(kind, _define(Activate(target, lanes, tag)));
  }

  /// The type that the elements of a generator have.
  DartType get _elementType {
    final type = routine.returnType, provider = library.typeProvider;
    return type is InterfaceType
        ? type.asInstanceOf(provider.iterableElement)?.typeArguments.single ??
              provider.dynamicType
        : provider.dynamicType;
  }

  /// Builds [id], which is one of the functions for a body with `sync*`.
  MirFunction generator(FunctionBody body, Declaration id, List<_Kind> types) {
    final part = sources._parts[id], element = [_elementType];
    final iterable = objects.own('GeneratedIterable', element);
    final iterator = objects.own('GeneratedIterator', element);
    final calls = _fieldNamed(iterator, '_body').kind as _Suspended;
    final starts = _fieldNamed(iterable, '_start').kind as _Suspended;
    switch (part) {
      case null:
        final values = _begin(types);
        final start = _activate(.start, id, values, starts);
        _exit(_as(_createOwn(iterable, [start]), _result));
      case .start:
        final values = _begin(types, calls);
        final arguments = values.sublist(0, values.length - 1);
        _exit(_activate(.body, id, arguments, calls));
      case .body:
        final plan = closures.plan(routine);
        // A context in the frame ends with the first suspension.
        if (plan.slots.isNotEmpty && !plan.traced ||
            this.element is LocalFunctionElement &&
                !closures.plan(routine.outer).traced) {
          at = body;
          throw const _OutsideSlice();
        }
        _iterator = _parameters(types, _Value.boolean).last.as(iterator.kind);
        _body(body);
    }
    return _finish(id);
  }

  _Field _fieldNamed(_Class cls, String name) =>
      cls.fields.entries.firstWhere((f) => f.key.name == name).value;

  /// Whether every path through [node] returned.
  bool _yield(YieldStatement node) {
    final type = _elementType, provider = library.typeProvider;
    if (node.star == null) {
      _suspendWith(_evaluated(node.expression, type));
      return false;
    }
    return _each(node, node.expression, as: provider.iterableType(type), (
      value,
      own,
    ) {
      _suspendWith(_checked(type, value, source: own));
      return false;
    });
  }

  void _suspendWith(_Typed value) {
    final iterator = _iterator!;
    final cls = (iterator.kind as _Instances).classes.single;
    final current = _fieldNamed(cls, '_current');
    _writeField(iterator.word, current, _as(value, current.kind));
    _define(Suspend(_literal(1)));
  }
}
