part of '../dartc_frontend.dart';

/// Where to report a library initializer that cannot complete on the new path.
final class BindingInitializer(
  final TopLevelVariableElement variable,
  Expression e,
) {
  final String name = variable.displayName;
  final int? constant = e.computeConstantValue()?.value?.toIntValue();
  final bool isFinal = variable.isFinal;
  final String path = variable.firstFragment.libraryFragment.source.fullName;
  final _location = (e.root as CompilationUnit).lineInfo.getLocation(e.offset);
  int get line => _location.lineNumber;
  int get column => _location.columnNumber;
}

bool _binding(Element? accessor) =>
    accessor is PropertyAccessorElement &&
    accessor.isOriginVariable &&
    accessor.variable is TopLevelVariableElement &&
    _int(accessor.variable.type);

extension on _Builder {
  _Typed _global(GetterElement get) => get.variable.isConst
      ? _constant(get.variable.computeConstantValue())
      : _staticCall(get, []);

  _Place _globalPlace(SetterElement setter, Element? getter) {
    final type = setter.formalParameters.single.type;
    return _Place(
      type,
      () => _global(getter as GetterElement),
      (value) => _staticCall(setter, [_parameter(type, value)]),
    );
  }

  MirFunction? accessor(
    Declaration id,
    Declaration getter,
    Expression init,
    BindingInitializer binding,
  ) {
    final lazy = binding.constant == null;
    final writes = element is SetterElement;
    if (!writes && !_int(init.staticType)) return null;
    final value = (getter: getter, bound: false);
    final bound = (getter: getter, bound: true);
    // Side-effect-free integer constants are already in the isolate image.
    _types = [if (writes) _Value.integer];
    _current = _block(_types.length);
    if (!writes && lazy) {
      final test = _define(ReadBinding(bound));
      final ready = _block(), initialize = _block();
      _current.end = Branch(test, Edge(ready.id), Edge(initialize.id));
      _current = ready;
      ready.end = Return(_define(ReadBinding(value)));
      _current = initialize;
    } else if (!writes) {
      _current.end = Return(_define(ReadBinding(value)));
      return _finish(id);
    }
    final result = writes
        ? _current.parameters.single
        : _as(_expression(init), _Value.integer).word;
    if (!writes && binding.isFinal && executable) {
      _require(
        _define(_not(ReadBinding(bound))),
        .other,
        'LateInitializationError',
        cold: true,
      );
    }
    _define(WriteBinding(value, result));
    if (lazy) _define(WriteBinding(bound, _literal(1)));
    _exit(writes ? _null : _integer(result));
    return _finish(id);
  }
}
