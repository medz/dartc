part of '../dartc_frontend.dart';

/// A library or static variable, in the words of its [kind].
final class LibraryVariable._(
  final PropertyInducingElement _variable,
  final VariableDeclaration _node,
  final _Kind _kind,

  /// The words it holds before the program starts. Null if they are not known
  /// then. A read computes the value first, or finds that there is none.
  final List<({int bits, String? reference})>? initial,
) {
  late final Declaration getter = declarationOf(_variable.getter!);
  String get name => _variable.displayName;
  bool get isFinal => _variable.isFinal;
  String get path => _variable.firstFragment.libraryFragment.source.fullName;
  late final _location = (_node.root as CompilationUnit).lineInfo.getLocation(
    (_node.initializer ?? _node).offset,
  );
  int get line => _location.lineNumber;
  int get column => _location.columnNumber;

  BindingWord _lane(int i) =>
      (getter: getter, lane: i, traced: _kind.lanes[i].traced);

  /// The word that is zero until the variable is bound. The first lane says so
  /// itself where every value has other bits there.
  late final BindingWord bound = switch (_kind) {
    _Value.string || _Instances(nullable: false) || _ListOf() => _lane(0),
    _Numbers(none: false) => _lane(0),
    _ => (getter: getter, lane: null, traced: false),
  };
}

bool _nonlocal(VariableElement variable) =>
    variable is TopLevelVariableElement ||
    variable is FieldElement && variable.isStatic;

bool _binding(Element? accessor) =>
    accessor is PropertyAccessorElement &&
    accessor.isOriginVariable &&
    _nonlocal(accessor.variable);

extension on LibraryMir {
  /// Needs the declarations of the library that declares [variable].
  LibraryVariable _variable(PropertyInducingElement variable) {
    final getter = declarationOf(variable.getter!);
    if (variables[getter] case final known?) return known;
    final node = _declarations.variables[variable];
    final kind = _declared(variable.type);
    if (node == null || kind == null || !_stored(kind)) {
      throw const _OutsideSlice();
    }
    return variables[getter] = ._(variable, node, kind, _initial(node, kind));
  }

  /// A library has only scalars and objects.
  bool _stored(_Kind kind) =>
      _representable(kind) &&
          (entry != null ||
              kind is _Instances ||
              kind.lanes.every((lane) => !lane.traced)) ||
      kind is _ListOf ||
      kind is _Record;

  List<_Word>? _initial(VariableDeclaration node, _Kind kind) {
    final init = node.initializer;
    if (init == null) {
      if (node.declaredFragment!.element.isLate) return null;
      return [for (final _ in kind.lanes) _bits(0)];
    }
    final constant = init.computeConstantValue()?.value;
    if (constant == null) return null;
    if (entry == null && kind.lanes.any((lane) => lane.traced)) return null;
    try {
      return _constantField(constant, kind);
    } on _OutsideSlice {
      return null;
    }
  }
}

/// [Implicit getters](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L1776-L1814)
extension on _Builder {
  /// A variable whose value is known before the program starts needs no call.
  _Typed _global(GetterElement get) {
    if (get.variable case final constant when constant.isConst) {
      return executable && constant is FieldElement && constant.isEnumConstant
          ? _enumValue(constant)
          : _constant(constant.computeConstantValue());
    }
    return switch (_startsBound(get)) {
      final variable? => _load(variable),
      null => _staticCall(get, []),
    };
  }

  _Place _globalPlace(SetterElement setter, Element? getter) {
    final type = setter.formalParameters.single.type;
    return _Place(type, () => _global(getter as GetterElement), (value) {
      final taken = _parameter(type, value);
      if (_startsBound(setter) case final variable?) {
        _store(variable, taken);
      } else {
        _staticCall(setter, [taken]);
      }
    });
  }

  LibraryVariable? _startsBound(PropertyAccessorElement accessor) {
    if (!_binding(accessor) ||
        !sources._declarations.complete(accessor.library)) {
      return null;
    }
    final variable = sources._variable(accessor.variable);
    return variable.initial == null ? null : variable;
  }

  _Typed _load(LibraryVariable variable) => _Typed(variable._kind, [
    for (final (i, _) in variable._kind.lanes.indexed)
      _define(ReadBinding(variable._lane(i))),
  ]);

  void _store(LibraryVariable variable, _Typed value) {
    for (final (i, word) in _as(value, variable._kind).lanes.indexed) {
      _define(WriteBinding(variable._lane(i), word));
    }
    if (variable.initial == null && variable.bound.lane == null) {
      _define(WriteBinding(variable.bound, _literal(1)));
    }
  }

  /// Fails if a final variable already has a value.
  void _unbound(LibraryVariable variable) => _require(
    _define(_not(ReadBinding(variable.bound))),
    .other,
    'LateInitializationError',
    cold: true,
  );

  MirFunction accessor(
    Declaration id,
    List<_Kind> types,
    LibraryVariable variable,
  ) {
    _types = types;
    _current = _block(types.fold(0, (n, t) => n + t.lanes.length));
    final init = variable._node.initializer;
    if (element is SetterElement) {
      final value = _typed(types, _current.parameters).single;
      if (variable.isFinal) _unbound(variable);
      _store(variable, value);
      _finishVoid();
    } else if (variable.initial != null) {
      _exit(_load(variable));
    } else {
      final test = _define(ReadBinding(variable.bound));
      final ready = _block(), empty = _block();
      _current.end = Branch(test, Edge(ready.id), Edge(empty.id));
      _current = ready;
      _exit(
        variable._kind.lanes.length == 1 && variable.bound.lane == 0
            ? .of(variable._kind, test)
            : _load(variable),
      );
      _current = empty;
      if (init == null) _callError(.other, 'LateInitializationError');
      final value = _as(
        _evaluated(init, variable._variable.type),
        variable._kind,
      );
      if (variable.isFinal && executable) _unbound(variable);
      _store(variable, value);
      _exit(value);
    }
    return _finish(id);
  }
}
