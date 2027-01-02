part of '../dartc_frontend.dart';

/// A library or static variable, in the words of its kind.
final class LibraryVariable._(
  final PropertyInducingElement _variable,
  final _Kind _kind,
  final InterfaceType? _made,

  /// The words it holds before the program starts. Null if they are not known
  /// then. A read computes the value first, or finds that there is none.
  final List<({int bits, String? reference})>? initial,
) {
  late final Declaration getter = declarationOf(_variable.getter);
  bool get isFinal => _variable.isFinal;

  BindingWord _lane(int i) =>
      BindingWord(getter, i, traced: _kind.lanes[i].traced);

  /// If the value is not known in advance, the word that is zero until the
  /// variable has one.
  BindingWord get given => _lane(0);

  /// The only word of a value not known in advance, or null if it has more.
  BindingWord? get single => switch (_kind) {
    _Late(value: _Kind(lanes: [_])) => _lane(_kind.lanes.length - 1),
    _ => null,
  };
}

bool _nonlocal(VariableElement variable) =>
    variable is TopLevelVariableElement ||
    variable is FieldElement && variable.isStatic;

bool _binding(Element? accessor) =>
    accessor is PropertyAccessorElement &&
    accessor.isOriginVariable &&
    _nonlocal(accessor.variable!);

extension on LibraryMir {
  /// Needs the declarations of the library that declares [variable].
  LibraryVariable _variable(PropertyInducingElement variable) {
    final getter = declarationOf(variable.getter);
    if (variables[getter] case final known?) return known;
    final made = _creationOf(variable, _Routine(variable.getter, const []));
    final kind = _heldKind(variable.type.erased, late: false, made: made);
    if (kind == null) throw const _OutsideSlice();
    final initial = _initial(variable, kind);
    return variables[getter] = ._(
      variable,
      initial == null ? _Late(kind) : kind,
      made,
      initial,
    );
  }

  /// A header without a tag, since nothing asks for it, and no elements.
  String get _emptyStorage => _constants.add(0, [_bits(0), _bits(0)]);

  List<_Word>? _initial(PropertyInducingElement variable, _Kind kind) {
    if (!variable.hasInitializer) {
      if (variable.isLate) return null;
      return [for (final _ in kind.lanes) _bits(0)];
    }
    final source = variable.source, init = variable.initializer;
    if (kind is _Storage && source.isCreation(init)) {
      final type = source.type(init) as InterfaceType;
      if (source.constructor(init, type).name == 'empty') {
        return [(bits: 0, reference: _emptyStorage)];
      }
    }
    final constant = source.constantOr(init);
    if (constant == null) return null;
    try {
      return _constantField(constant, kind);
    } on _OutsideSlice {
      return null;
    }
  }
}

/// [Implicit getters](https://github.com/dart-lang/language/blob/43fde37774b665d7b6b59070931c3347d63d7949/specification/dartLangSpec.tex#L1778-L1816)
extension on _Builder {
  /// A variable whose value is known before the program starts needs no call.
  _Typed _global(GetterElement get) {
    if (get.variable case final constant? when constant.isConst) {
      return _constant(constant.constant);
    }
    if (sources._flagOf(get) case final known?) return _flag(known);
    if (_isPrimitive(get)) return _primitive(get.name, const []);
    if (_isNative(get)) return _externalVariable(get);
    if (get.isExternal) {
      if (_staticMemory(get) case final memory?) return memory;
    }
    return switch (_startsBound(get)) {
      final variable? => _load(variable),
      null => _staticCall(_Routine(get, const []), []),
    };
  }

  _Place _globalPlace(SetterElement setter, Element? getter) {
    final type = setter.formalParameters.single.type;
    return _Place(type, () => _global(getter as GetterElement), (value) {
      final taken = _parameter(type, value);
      if (_isNative(setter)) {
        _externalVariable(setter, taken);
      } else if (_startsBound(setter) case final variable?) {
        _store(variable, taken);
      } else {
        _staticCall(_Routine(setter, const []), [taken]);
      }
    });
  }

  LibraryVariable? _startsBound(PropertyAccessorElement accessor) {
    _connect(accessor);
    if (!_binding(accessor)) return null;
    final variable = sources._variable(accessor.variable!);
    return variable.initial == null ? null : variable;
  }

  _Typed _load(LibraryVariable variable) => _outOfWords(
    _Typed(
      variable._kind,
      [
        for (final (i, _) in variable._kind.lanes.indexed)
          _define(ReadBinding(variable._lane(i))),
      ],
      variable._made,
      variable._made,
    ),
  );

  void _store(LibraryVariable variable, _Typed value) {
    if (variable._variable
        case VariableElement(name: 'printLine', :final library)
        when library.uri.path == 'dartc_libraries/printing.dart') {
      sources._redirectPrint();
    }
    for (final (i, word) in _as(value, variable._kind).lanes.indexed) {
      _define(
        WriteBinding(
          variable._lane(i),
          word,
          isUpper: _isUpper(variable._kind, i),
        ),
      );
    }
  }

  _LateSlot _bindingSlot(LibraryVariable variable) => (
    variable: variable._variable,
    initializer: variable._variable.hasInitializer
        ? variable._variable.initializer
        : null,
    load: () => _load(variable),
    store: (value) => _store(variable, value),
  );

  /// The getter or setter of a [variable] outside every function.
  MirFunction accessor(
    Declaration id,
    List<_Kind> types,
    PropertyInducingElement variable,
  ) {
    _parameters(types);
    final global = _nonlocal(variable) ? sources._variable(variable) : null;
    final slot = global == null
        ? _fieldSlot(_this!, variable as FieldElement)
        : _bindingSlot(global);
    final known = global?.initial != null;
    declaring = variable;
    if (!known) closures.plan(variable);
    if (element is GetterElement) {
      _exit(known ? slot.load() : _readLate(slot));
    } else {
      final value = _readVariable(element.formalParameters.single);
      known ? slot.store(value) : _writeLate(slot, value);
      _finishVoid();
    }
    return _finish(id);
  }
}
