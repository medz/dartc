part of '../dartc_frontend.dart';

enum _Access() {
  method,
  getter,
  setter,
}

/// A missing member's selector and argument names are fixed at its call site.
/// Its argument values belong to this particular evaluation.
final class _Invocation(
  final _Access access,
  final int member,
  final List<int?> names,
  final List<_Kind> kinds,
) implements _Kind {
  bool traced(int i) => _referenceKind(kinds[i]) || kinds[i] == _Value.string;
  late final references = [
    for (var i = 0; i < kinds.length; i++)
      if (traced(i)) i,
  ];
  late final positional = [
    for (final (i, name) in names.indexed)
      if (name == null) i,
  ];
  late final named = {for (final (i, name) in names.indexed) ?name: i};
  @override
  String get key =>
      '$access$member:${names.join('.')}/${kinds.map((k) => k.key).join('.')}';
}

String _symbolText(SymbolLiteral node) {
  final parts = node.components;
  if (parts.length > 1 && parts.any((p) => p.lexeme.startsWith('_'))) {
    throw const _OutsideSlice();
  }
  return parts.map((p) => p.lexeme).join('.');
}

typedef _ArgumentView = ({
  Expression invocation,
  _Invocation shape,
  String property,
});

extension on _Builder {
  /// [Ordinary method invocation](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L14603-L14629)
  ValueId _missing(
    ExecutableElement handler,
    _Instances receivers,
    ValueId receiver,
    String name,
    List<_Argument> args, {
    _Access access = .method,
  }) {
    if (_inspects && handler.library.isDartCore) _absentMember();
    if (handler.library.isInSdk ||
        handler.formalParameters.length != 1 ||
        _valueType(handler.formalParameters.single.type) != _Value.invocation ||
        args.any(
          (a) => _inspects ? !_representable(a.kind) : a.kind != _Value.integer,
        )) {
      throw const _OutsideSlice();
    }
    final shape = _Invocation(
      access,
      objects.symbol(access == .setter ? '$name=' : name, element.library),
      [
        for (final a in args)
          a.name == null ? null : objects.symbol(a.name!, element.library),
      ],
      [for (final a in args) a.kind],
    );
    // A scalar-only invocation stays in the caller's frame. A handler
    // may pass it on or collect before reading any of the arguments.
    final refs = shape.references;
    final tag = refs.isEmpty
        ? null
        : sources._traced((strong: refs, weak: null));
    final invocation = _define(
      NewInstance(tag, args.length, storage: tag == null ? .frame : .heap),
    );
    for (final (i, a) in args.indexed) {
      _define(WriteField(invocation, i, a.value, reference: shape.traced(i)));
    }
    return _callMember(handler, receivers, receiver, [
      (name: null, kind: shape, value: invocation),
    ]);
  }

  _Kind? _dynamicKind(Expression node) {
    if (node is MethodInvocation && _isApply(node)) {
      final fn = node.argumentList.arguments.firstOrNull?.argumentExpression;
      if (fn != null) {
        if (_kind(fn) case final _Functions f) return _invokedKind(f);
      }
    }
    if (node case MethodInvocation(
      target: final target?,
      methodName: SimpleIdentifier(name: 'call'),
    )) {
      if (_kind(target) case final _Functions f) return _invokedKind(f);
    }
    if (node is IndexExpression) {
      final view = _view(node.target);
      if (view == null) return null;
      final i = _argumentIndex(view, node.index);
      return i == null ? _Value.nullValue : view.shape.kinds[i];
    }
    if (node case MethodInvocation(target: final target?)) {
      final kind = _kind(target);
      if (kind is _Instances) {
        final results = {
          for (final c in kind.classes) _functionResult(_lookupMethod(c, node)),
        };
        if (results.length == 1 &&
            results.single != _Value.dynamicValue &&
            results.single != _Value.instance) {
          return results.single;
        }
      }
    }
    if (_inspects &&
        (node is MethodInvocation ||
            node is BinaryExpression && node.operator.lexeme == '??' ||
            node is PropertyAccess ||
            node is PrefixedIdentifier ||
            node is SimpleIdentifier && node.element is GetterElement)) {
      return _Value.managed;
    }
    return null;
  }

  _ArgumentView? _view(Expression? node) {
    if (node is ParenthesizedExpression) return _view(node.expression);
    if (node is! PrefixedIdentifier &&
        (node is! PropertyAccess || node.isNullAware)) {
      return null;
    }
    final (target, member) = _property(node!);
    if (target == null) return null;
    final shape = _kind(target);
    if (shape is! _Invocation ||
        !const {
          'positionalArguments',
          'namedArguments',
          'typeArguments',
        }.contains(member.name)) {
      return null;
    }
    return (invocation: target, shape: shape, property: member.name);
  }

  int? _argumentIndex(_ArgumentView view, Expression index) {
    if (view.property == 'namedArguments' && index is SymbolLiteral) {
      return view.shape.named[objects.symbol(
        _symbolText(index),
        element.library,
      )];
    }
    if (view.property == 'positionalArguments' && index is IntegerLiteral) {
      final n = index.value;
      if (n != null && n >= 0 && n < view.shape.positional.length) {
        return view.shape.positional[n];
      }
    }
    throw const _OutsideSlice();
  }

  ValueId _invocationIndex(IndexExpression index) {
    final view = _view(index.target);
    if (view == null || index.isNullAware) throw const _OutsideSlice();
    final receiver = _expression(view.invocation);
    final slot = _argumentIndex(view, index.index);
    return _define(
      slot == null
          ? NullLiteral()
          : ReadField(receiver, slot, reference: view.shape.traced(slot)),
    );
  }

  ValueId? _invocationProperty(Expression target, String name) {
    if (_kind(target) case final _Invocation shape) {
      _expression(target);
      return _define(
        IntLiteral(switch (name) {
          'memberName' => shape.member,
          'isMethod' => shape.access == .method ? 1 : 0,
          'isGetter' => shape.access == .getter ? 1 : 0,
          'isSetter' => shape.access == .setter ? 1 : 0,
          'isAccessor' => shape.access != .method ? 1 : 0,
          _ => throw const _OutsideSlice(),
        }),
      );
    }
    final view = _view(target);
    if (view == null) return null;
    _expression(view.invocation);
    final count = switch (view.property) {
      'namedArguments' => view.shape.named.length,
      'positionalArguments' => view.shape.positional.length,
      _ => 0,
    };
    return _define(
      IntLiteral(switch (name) {
        'length' => count,
        'isEmpty' => count == 0 ? 1 : 0,
        'isNotEmpty' => count == 0 ? 0 : 1,
        _ => throw const _OutsideSlice(),
      }),
    );
  }
}

/// Dynamic selection can only use source implementations when a public
/// core member with the same name cannot intercept the call.
extension on _Builder {
  Never _absentMember() => _callError(.missingMethod, 'NoSuchMethodError');

  _Instances _dynamicTargets(
    _Kind? kind,
    ValueId receiver,
    ExecutableElement? Function(InterfaceElement) member,
  ) {
    final provider = element.library.typeProvider;
    if (kind is! _Instances && kind != _Value.managed) {
      final core = _coreType(kind);
      if (core == null || member(core.element) != null) {
        throw const _OutsideSlice();
      }
      _absentMember();
    }
    for (final type in [
      if (kind is! _Instances || kind.nullable) provider.nullType,
      if (kind is! _Instances) ...[
        provider.intType,
        provider.doubleType,
        provider.stringType,
        provider.boolType,
      ],
    ]) {
      if (member(type.element) != null) throw const _OutsideSlice();
    }
    final selected = <_Class>[];
    for (final c
        in kind is _Instances ? kind.classes : objects.classes.values) {
      if (c.element case ClassElement(isAbstract: true)) continue;
      if (member(c.element) != null) {
        selected.add(c);
      }
    }
    if (selected.isEmpty) _absentMember();
    if (kind is! _Instances ||
        kind.nullable ||
        kind.classes.length != selected.length) {
      final tag = _define(ValueTag(receiver, _tags));
      var found = _define(IntLiteral(0));
      for (final c in selected) {
        final match = _define(WordEquals(tag, _define(IntLiteral(c.tag))));
        found = _define(IntAdd(found, match));
      }
      _require(found, .missingMethod, 'NoSuchMethodError');
    }
    return _Instances(selected);
  }

  MethodElement? _handler(InterfaceElement e) {
    final m = e.lookUpConcreteMethod('noSuchMethod', element.library);
    return m == null || m.library.isInSdk ? null : m;
  }

  bool _applies(ExecutableElement method, MethodInvocation node) =>
      method.name == node.methodName.name &&
      _argumentSlots(
            method,
            node.argumentList.arguments.map(
              (a) => a is NamedArgument ? a.name.lexeme : null,
            ),
          ) !=
          null;

  /// Evaluate the receiver and arguments before looking up the method.
  ValueId _dynamicMethod(MethodInvocation node) {
    final target = node.target!;
    final receiver = _expression(target, passing: true);
    final args = _arguments(node.argumentList);
    final name = node.methodName.name;
    MethodElement? method(InterfaceElement e) {
      final m = e.lookUpConcreteMethod(name, element.library);
      // A getter can be callable and a core interface can declare an
      // abstract method supplied by its runtime class. Neither is missing.
      if (m == null &&
          (e.lookUpGetter(name: name, library: element.library) != null ||
              e.lookUpMethod(name: name, library: element.library) != null)) {
        throw const _OutsideSlice();
      }
      if (m != null && _applies(m, node)) return m;
      return _handler(e);
    }

    final domain = _dynamicTargets(_kind(target), receiver, method);
    return _dispatch(domain, receiver, (c) => method(c.element)!, (m, types) {
      final value = _applies(m, node)
          ? _callMember(m, types, receiver, args, dynamicCall: true)
          : _missing(m, types, receiver, name, args);
      return _adjustResult(m, value, _kind(node));
    });
  }

  /// [Getter lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15113-L15135)
  /// [Setter lookup](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L15936-L15957)
  ValueId _dynamicField(Expression source, String name, [Expression? rhs]) {
    if (source.staticType is! DynamicType) throw const _OutsideSlice();
    final receiver = _expression(source, passing: true);
    final kind = rhs == null ? _Value.integer : _kind(rhs);
    if (kind == null) throw const _OutsideSlice();
    final value = rhs == null ? null : _expression(rhs, passing: true);
    ExecutableElement? field(InterfaceElement e) {
      if (rhs != null) {
        return e.lookUpSetter(name: name, library: element.library) ??
            _handler(e);
      }
      final get = e.lookUpGetter(name: name, library: element.library);
      // Reading a method would produce a tear-off.
      if (get == null &&
          e.lookUpMethod(name: name, library: element.library) != null) {
        throw const _OutsideSlice();
      }
      return get ?? _handler(e);
    }

    final domain = _dynamicTargets(_kind(source), receiver, field);
    return _dispatch(domain, receiver, (c) => field(c.element)!, (
      accessor,
      types,
    ) {
      if (accessor is PropertyAccessorElement) {
        return _accessor(
          accessor,
          types,
          receiver,
          _Value.managed,
          value,
          kind,
        );
      }
      final result = _missing(accessor, types, receiver, name, [
        if (value != null) (name: null, kind: kind, value: value),
      ], access: value == null ? .getter : .setter);
      return value ?? _adjustResult(accessor, result, _Value.managed);
    });
  }
}
