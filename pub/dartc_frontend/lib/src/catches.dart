part of '../dartc_frontend.dart';

enum _ExceptionKind() {
  integer,
  missingMethod,
  typeError,
  state,
  format,
  range;

  int get tag => index + 1;
  int get bit => 1 << index;
}

final class _CatchMode(final int bits) implements _Kind {
  @override
  String get key => 'catch$bits';
}

final class _Handler(final CatchClause clause) {
  final throws = <(_Block, ValueId)>[];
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
    _ => null,
  };
}

extension on _Builder {
  int get _catchBits =>
      _inherited | _handlers.keys.fold(0, (bits, k) => bits | k.bit);

  void _exceptionExit(_ExceptionKind kind, ValueId value) {
    _lastUses();
    if (_handlers[kind] case final h?) {
      h.throws.add((_current, value));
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
    if (_catchBits != 0 || !executable) throw const _OutsideSlice();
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

  bool _tryBody(TryStatement node) {
    if (node.finallyBlock != null) throw const _OutsideSlice();
    final clauses = node.catchClauses;
    if (clauses.isEmpty || clauses.any((c) => _catchKind(c) == null)) {
      if (_catchBits != 0) throw const _OutsideSlice();
      guarded = true;
      return _statement(node.body);
    }
    typedGuard = true;
    final own = <_ExceptionKind, _Handler>{};
    for (final c in clauses) {
      own.putIfAbsent(_catchKind(c)!, () => _Handler(c));
    }
    final outer = Map.of(_handlers);
    _handlers.addAll(own);
    final normal = <_Block>[if (!_statement(node.body)) _current];
    _handlers
      ..clear()
      ..addAll(outer);
    for (final entry in own.entries) {
      final h = entry.value;
      if (h.throws.isEmpty) continue;
      final block = _block(1);
      for (final (from, payload) in h.throws) {
        from.end = Jump(Edge(block.id, [payload]));
      }
      _current = block;
      final p = h.clause.exceptionParameter?.declaredFragment?.element;
      if (p != null && entry.key == _ExceptionKind.integer) {
        if (_cells[p] case final cell?) {
          _define(WriteCell(cell.$1, cell.$2, block.parameters.single));
        }
        _bind(p, _Value.integer, block.parameters.single);
      }
      if (!_statement(h.clause.body)) normal.add(_current);
    }
    if (normal.isEmpty) return true;
    if (normal.length == 1) {
      _current = normal.single;
    } else {
      final join = _block();
      for (final b in normal) {
        b.end = Jump(Edge(join.id));
      }
      _current = join;
    }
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
      final area = _define(NewCells(closures.plan(target).slots.length));
      types = [...types, _Value.context];
      args = [...args, area];
    }
    final bits = target.library.isInSdk || _binding(target) ? 0 : _catchBits;
    if (bits == 0 || sources._nonthrowingLeaf(target)) {
      return _define(
        StaticCall(
          request(target, types),
          args,
          signature: _callSignature(target, types),
        ),
      );
    }
    if (target.returnType.isDartCoreDouble ||
        _recordWidth(target.returnType) != 0) {
      throw const _OutsideSlice();
    }
    // The payload comes back in the status cells, so the result register
    // holds only what the call returns.
    final status = _define(NewCells(2));
    _define(WriteCell(status, 0, _define(IntLiteral(0))));
    final value = _define(
      StaticCall(request(target, [...types, _CatchMode(bits)]), [
        ...args,
        status,
      ], signature: _callSignature(target, types)),
    );
    final tag = _define(ReadCell(status, 0));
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
