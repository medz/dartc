part of '../dartc_frontend.dart';

enum _ExceptionKind() {
  integer,
  missingMethod,
  typeError,
  state,
  format,
  range,
  argument,
  unsupported,
  other;

  int get tag => index + 1;
  int get bit => 1 << index;
}

final class _CatchMode(final int bits) implements _Kind {
  @override
  String get key => 'catch$bits';
}

final class _Handler(final CatchClause clause, final List<Element> variables) {
  final throws = <(_Block, List<ValueId>)>[];
}

/// Ends the current expression when control has transferred to a handler.
final class const _Abrupt() implements Exception;

_ExceptionKind? _catchKind(CatchClause clause) {
  if (clause.stackTraceParameter != null) return null;
  final t = clause.exceptionType?.type;
  if (t is! InterfaceType ||
      !t.element.library.isDartCore ||
      t.nullabilitySuffix != .none) {
    return null;
  }
  return switch (t.element.name) {
    'int' => _ExceptionKind.integer,
    'NoSuchMethodError' => _ExceptionKind.missingMethod,
    'TypeError' => _ExceptionKind.typeError,
    'StateError' => _ExceptionKind.state,
    'FormatException' => _ExceptionKind.format,
    'RangeError' => _ExceptionKind.range,
    'ArgumentError' => _ExceptionKind.argument,
    'UnsupportedError' => _ExceptionKind.unsupported,
    _ => null,
  };
}

extension on _Builder {
  int get _catchBits =>
      (_callback?.exceptional == null
          ? _inherited
          : (1 << _ExceptionKind.values.length) - 1) |
      _handlers.keys.fold(0, (bits, k) => bits | k.bit);

  void _exceptionExit(_ExceptionKind kind, ValueId value) {
    _lastUses();
    if (_handlers[kind] case final h?) {
      // A failing assignment has not installed its result. Pass the last
      // successful bindings at this particular throw site to the catch.
      h.throws.add((_current, [..._values(h.variables), value]));
    } else if (_callback?.exceptional case final result?) {
      _current.cold = true;
      _current.end = Return(_define(IntLiteral(result)));
    } else if (_inherited & kind.bit != 0) {
      _define(WriteCell(_exceptionOut!, 0, _define(IntLiteral(kind.tag))));
      _define(WriteCell(_exceptionOut!, 1, value));
      _current.end = Return(_define(IntLiteral(0)));
    } else {
      throw const _OutsideSlice();
    }
  }

  Never _raise(_ExceptionKind kind, ValueId value) {
    _exceptionExit(kind, value);
    throw const _Abrupt();
  }

  ValueId _sourceThrow(Expression e) {
    final kind = _kind(e);
    if (kind == _Value.integer &&
        _catchBits & _ExceptionKind.integer.bit != 0) {
      _raise(_ExceptionKind.integer, _expression(e));
    }
    if (_catchBits & _ExceptionKind.other.bit != 0 &&
        const {_Value.boolean, _Value.floating, _Value.string}.contains(kind)) {
      // None of the typed handlers match these values. Evaluation still
      // precedes the throw, but the native caller cannot see its payload.
      _expression(e);
      _raise(_ExceptionKind.other, _define(IntLiteral(0)));
    }
    if (!executable || _catchBits != 0 && kind != _Value.integer) {
      throw const _OutsideSlice();
    }
    if (_inspects) _uncaught(e);
    if (kind != _Value.integer &&
        (kind is! _Instances || kind.nullable) &&
        !(kind == _Value.managed &&
            element.library.typeSystem.isNonNullable(e.staticType!))) {
      throw const _OutsideSlice();
    }
    final value = _expression(e, passing: true);
    final error = kind == _Value.integer ? _asObject(value) : value;
    // The distinct exceptional edge never returns. Keep the payload live
    // while capturing the trace, even if either library operation collects.
    final core = element.library.typeProvider.objectElement.library;
    final current = core.getClass('StackTrace')!.getGetter('current')!;
    final raise = core.getClass('Error')!.getMethod('throwWithStackTrace')!;
    final trace = _define(
      StaticCall(
        sources._libraryCall(current, e),
        [],
        signature: const CallSignature(returnsReference: true),
      ),
    );
    final thrown = _define(
      StaticCall(sources._libraryCall(raise, e), [
        error,
        trace,
      ], signature: const CallSignature(references: {0, 1})),
    );
    _exit(thrown);
    throw const _Abrupt();
  }

  ValueId _asObject(ValueId word) {
    final value = _define(NewInstance(sources.integerTag, 1, storage: .heap));
    _define(WriteField(value, 0, word));
    return value;
  }

  /// A [wildcard](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/accepted/3.7/wildcard-variables/feature-specification.md#L116-L138)
  /// needs no exception object. Only a closed call can route every
  /// exceptional exit to a local block.
  bool _wildcardHandler(CatchClause c) =>
      _inspects &&
      c.exceptionType == null &&
      c.stackTraceParameter == null &&
      c.exceptionParameter?.name.lexeme == '_' &&
      element.library.featureSet.isEnabled(Feature.wildcard_variables);

  bool _tryBody(TryStatement node) {
    if (node.finallyBlock != null) throw const _OutsideSlice();
    final variables = _modified(node);
    final own = <_ExceptionKind, _Handler>{};
    for (final c in node.catchClauses) {
      final handler = _Handler(c, variables);
      if (_catchKind(c) case final kind?) {
        own.putIfAbsent(kind, () => handler);
        // RangeError extends ArgumentError. The first matching clause wins.
        if (kind == .argument) own.putIfAbsent(.range, () => handler);
      } else if (_wildcardHandler(c)) {
        // Earlier clauses keep their edges. The rest share one block.
        for (final kind in _ExceptionKind.values) {
          own.putIfAbsent(kind, () => handler);
        }
        break;
      } else {
        if (_catchBits != 0) throw const _OutsideSlice();
        guarded = true;
        return _protected(node.body);
      }
    }
    typedGuard = true;
    final outer = Map.of(_handlers);
    _handlers.addAll(own);
    final normal = <(_Block, List<ValueId>)>[
      if (!_protected(node.body)) (_current, _values(variables)),
    ];
    _handlers
      ..clear()
      ..addAll(outer);
    for (final h in own.values.toSet()) {
      if (h.throws.isEmpty) continue;
      final block = _block(variables.length + 1);
      for (final (from, args) in h.throws) {
        from.end = Jump(Edge(block.id, args));
      }
      _enter(block, variables, block.parameters);
      final p = h.clause.exceptionParameter?.declaredFragment?.element;
      if (p != null && _int(p.type)) {
        _initialize(p, _Value.integer, block.parameters.last);
      } else if (_cells.containsKey(p)) {
        throw const _OutsideSlice();
      }
      if (!_statement(h.clause.body)) {
        normal.add((_current, _values(variables)));
      }
    }
    if (normal.isEmpty) return true;
    _joinPaths(variables, normal);
    return false;
  }

  ValueId _staticCall(
    ExecutableElement target,
    List<_Kind> types,
    List<ValueId> args,
  ) {
    final factory = _valueType(target.returnType) == _Value.function;
    if (factory) {
      closures.factory(target);
      final plan = closures.plan(target);
      final area = _newContext(plan);
      types = [
        ...types,
        _inspects && plan.traced ? _Value.heapContext : _Value.context,
      ];
      args = [...args, area];
    }
    final bits = target.library.isInSdk || _binding(target) ? 0 : _catchBits;
    if (bits == 0 || sources._nonthrowingLeaf(target)) {
      return _define(
        StaticCall(
          request(target, types),
          args,
          signature: _callSignature(target, types, closed: sources._closed),
        ),
      );
    }
    if (target.returnType.isDartCoreDouble ||
        _recordWidth(target.returnType) != 0) {
      throw const _OutsideSlice();
    }
    return _catching(
      request(target, [...types, _CatchMode(bits)]),
      args,
      _callSignature(target, types, closed: sources._closed),
      bits,
    );
  }

  ValueId _catching(
    Declaration id,
    List<ValueId> args,
    CallSignature signature,
    int bits,
  ) {
    // The payload comes back in the status cells, so the result register
    // holds only what the call returns.
    final status = _define(NewCells(2));
    _define(WriteCell(status, 0, _define(IntLiteral(0))));
    final value = _define(
      StaticCall(id, [...args, status], signature: signature),
    );
    final tag = _define(ReadCell(status, 0));
    if (_callback?.exceptional != null && _handlers.isEmpty) {
      // All nonzero tags choose the same native result.
      final bad = _block(), good = _block();
      _current.end = Branch(tag, Edge(bad.id), Edge(good.id));
      _current = bad;
      _exceptionExit(_ExceptionKind.other, tag);
      _current = good;
      return value;
    }
    final failures = [
      for (final k in _ExceptionKind.values)
        if (bits & k.bit != 0) k,
    ];
    for (final k in failures) {
      final test = _define(WordEquals(tag, _define(IntLiteral(k.tag))));
      final yes = _block(), no = _block();
      _current.end = Branch(test, Edge(yes.id), Edge(no.id));
      _current = yes;
      _exceptionExit(k, _define(ReadCell(status, 1)));
      _current = no;
    }
    return value;
  }
}

extension on _Builder {
  bool _protected(Statement body) {
    _tries++;
    try {
      return _statement(body);
    } finally {
      _tries--;
    }
  }

  /// No handler can catch [e] outside every try statement of a closed
  /// program, so the isolate ends with the text of the thrown object.
  /// [Throw](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L11747-L11790)
  Never _uncaught(Expression e) {
    if (_tries != 0) throw const _OutsideSlice();
    final kind = _kind(e);
    final value = _expression(e, passing: true);
    if (kind == _Value.managed || kind is _Instances && kind.nullable) {
      final present = _define(
        WordEquals(_define(IsNull(value)), _define(IntLiteral(0))),
      );
      _require(present, .typeError, 'TypeError');
    }
    if (kind == _Value.integer) {
      final text = _define(
        IntegerText(['Unhandled exception:\n', '\n'], [value]),
      );
      _exit(_define(StaticCall(commandError, [text])));
      throw const _Abrupt();
    }
    final message = _concatenate([
      _stringConstant('Unhandled exception:\n'),
      _stringOf(value, kind),
      _stringConstant('\n'),
    ]);
    _exit(_define(WriteString(message, error: true)));
    throw const _Abrupt();
  }
}
