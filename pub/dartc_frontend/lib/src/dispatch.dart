part of '../dartc_frontend.dart';

/// Services that a value of any class can need. Each program has its own.
const _equalsGeneral = (library: 'dartc:general', name: '==');
const _identicalGeneral = (library: 'dartc:general', name: 'identical');
const _toStringGeneral = (library: 'dartc:general', name: 'toString');
const _instanceGeneral = (library: 'dartc:general', name: 'instanceText');

/// A function whose code depends on the classes that the program creates, so
/// it is built when they are known. It reads names as [scope] does. Its
/// [emit] gives the result, or null if it returned on each path.
final class _Deferred(
  final _Routine scope,
  final List<_Kind> kinds,
  final _Kind result,
  final _Typed? Function(_Builder builder, List<_Typed> arguments) emit,
);

extension on LibraryMir {
  /// Calls through an unknown receiver still bind defaults and check
  /// covariance, like any other call.
  MirFunction? _complete(Declaration id) {
    final call = _deferred[id]!;
    final f = _Builder(call.scope, this);
    final arguments = f._begin(call.kinds, call.result);
    try {
      if (call.emit(f, arguments) case final result?) {
        f._exit(f._as(result, call.result));
      }
    } on _Abrupt {
      // The last path ended in a throw.
    } on _OutsideSlice {
      if (f.at case final at?) refusals[id] = at;
      return null;
    }
    signatures?[id] = f._blocks.first.parameters.length;
    return f._finish(id);
  }
}

extension on _Builder {
  /// Names the function [id], which [emit] writes at the end.
  void _deferred(
    Declaration id,
    List<_Kind> kinds,
    _Kind result,
    _Typed? Function(_Builder builder, List<_Typed> arguments) emit,
  ) {
    sources._deferred[id] ??= _Deferred(routine, kinds, result, emit);
    if (at case final at?) sources.uses.putIfAbsent(id, () => at);
  }

  /// Calls the deferred function [id], which [emit] writes.
  _Typed _defer(
    Declaration id,
    List<_Typed> arguments,
    _Kind result,
    _Typed? Function(_Builder builder, List<_Typed> arguments) emit,
  ) {
    _deferred(id, [for (final a in arguments) a.kind], result, emit);
    return _calling(id, arguments, result);
  }

  ValueId _generalCall(Declaration op, List<ValueId> words) {
    final (result, emit) = switch (op) {
      _toStringGeneral => (_Value.string, (_Builder f) => f._toStringBody()),
      _equalsGeneral => (_Value.boolean, (_Builder f) => f._equalsBody()),
      _ => (_Value.boolean, (_Builder f) => f._identicalBody()),
    };
    return _defer(
      op,
      [for (final word in words) .of(_Value.managed, word)],
      result,
      (f, _) {
        emit(f);
        return null;
      },
    ).word;
  }

  /// Nothing has caught the object, so the isolate ends with its text. If
  /// that throws in turn, there is no text.
  void _uncaughtBody() {
    final object = _Typed.of(_Value.managed, _current.parameters.first);
    final (handler, _) = _guarded(const [], () {
      final text = _concatenate([
        _text('Unhandled exception:\n').word,
        _stringOf(object).word,
        _text('\n').word,
      ]);
      _reported(text.word);
      return true;
    });
    if (handler.throws.isEmpty) return;
    _handle(handler);
    _reported(_text('Unhandled exception\n').word);
  }

  void _reported(ValueId text) =>
      _end(.of(_Value.nullValue, _define(WriteString(text, error: true))));

  /// Continues in a block taken when [tags] include the [tag] value.
  void _onTag(ValueId tag, Iterable<int> tags, void Function() matched) {
    var hit = _literal(0);
    for (final t in tags) {
      hit = _define(IntAdd(hit, _define(WordEquals(tag, _literal(t)))));
    }
    final yes = _block(), no = _block();
    _current.end = Branch(hit, Edge(yes.id), Edge(no.id));
    _current = yes;
    matched();
    _current = no;
  }

  List<_Class> get _covered => objects.all(sources._generalInstances);

  /// The method [name] of [c], or null for the one of Object.
  _Routine? _sourceMember(_Class c, String name) {
    final m = c.member(_message(.method, name))?.routine;
    return switch (m?.element.enclosingElement) {
      null || ClassElement(isDartCoreObject: true) => null,
      _ => m,
    };
  }

  _Typed _invoke(_Routine m, _Typed receiver, [ValueId? other]) {
    at = sources._bodyOf(m.element);
    final operand = other == null ? null : _Typed.of(_Value.managed, other);
    if (operand != null && !m.element.formalParameters.single.isCovariant) {
      // Both operands are non-null and Object accepts every such value.
      return _staticCall(m, [receiver, operand]);
    }
    return _callMember(m, receiver, [
      if (operand != null) (name: null, value: operand),
    ]);
  }

  List<(int, Scalar)> get _generalNumbers => [
    if (sources._generalScalars.contains(Scalar.integer))
      (_tags.integer, Scalar.integer),
    if (sources._generalScalars.contains(Scalar.floating))
      (_tags.floating, Scalar.floating),
  ];

  _Typed _instanceText(_Class c, _Typed receiver) {
    final method = _sourceMember(c, 'toString');
    return method == null ? _objectText(receiver) : _invoke(method, receiver);
  }

  /// What the toString of Object, or of Enum, tells of [receiver].
  _Typed _objectText(_Typed receiver) {
    final kind = receiver.kind;
    if (kind is! _Instances || kind.types.isNotEmpty) {
      throw const _OutsideSlice();
    }
    return _selectByTag(
      kind.classes.length,
      () => _define(ClassTag(receiver.word)),
      (i) => kind.classes[i].tag,
      (lo, hi) => hi == lo + 1 ? _classText(kind.classes[lo], receiver) : null,
    );
  }

  _Typed _classText(_Class c, _Typed receiver) {
    if (c.element case final EnumElement e) {
      return _constantName(e, receiver, '${e.name}.');
    }
    return _text("Instance of '${c.type.getDisplayString()}'");
  }

  _Typed _constantName(EnumElement e, _Typed receiver, [String prefix = '']) =>
      _selectByTag(
        e.constants.length,
        () => _define(ReadField(receiver.word, 0)),
        (i) => i,
        (lo, hi) =>
            hi == lo + 1 ? _text('$prefix${e.constants[lo].name}') : null,
      );

  /// The name of an enum value of any class.
  _Typed _enumName(_Typed value) {
    final kind = value.kind as _Instances;
    if (kind.nullable) throw const _OutsideSlice();
    if (kind.types.isNotEmpty) {
      return _defer(
        (library: 'dartc:members', name: '${kind.key}.name'),
        [value],
        _Value.string,
        (f, words) => f._enumName(words.single.as(f.objects.whole(kind))),
      );
    }
    return _selectByTag(
      kind.classes.length,
      () => _define(ClassTag(value.word)),
      (i) => kind.classes[i].tag,
      (lo, hi) => hi == lo + 1
          ? _constantName(kind.classes[lo].element as EnumElement, value)
          : null,
    );
  }

  /// What the toString of Object tells of any instance.
  _Typed _instanceTextOf(_Typed object) =>
      _defer(_instanceGeneral, [_toGeneral(object)], _Value.string, (f, words) {
        final covered = f._covered;
        if (covered.isEmpty) f._unreachable();
        return f._objectText(words.single.as(_Instances(covered)));
      });

  void _toStringBody() {
    final tags = _tags, value = _current.parameters.first;
    final tag = _define(ValueTag(value, tags));
    _onTag(tag, [
      tags.narrow,
      tags.wide,
    ], () => _exit(.of(_Value.string, value)));
    for (final (type, kind, service) in [
      if (sources._generalScalars.contains(Scalar.integer))
        (tags.integer, Scalar.integer, integerString),
      if (sources._generalScalars.contains(Scalar.floating))
        (tags.floating, Scalar.floating, floatingString),
    ]) {
      _onTag(tag, [
        type,
      ], () => _exit(_decimal(service, _define(FromGeneral(value, kind)))));
    }
    if (sources._generalScalars.contains(Scalar.boolean)) {
      _onTag(tag, [tags.boolean], () {
        final yes = _block(), no = _block();
        _current.end = Branch(
          _define(FromGeneral(value, .boolean)),
          Edge(yes.id),
          Edge(no.id),
        );
        _current = yes;
        _exit(_text('true'));
        _current = no;
        _exit(_text('false'));
      });
    }
    for (final c in _covered) {
      _onTag(tag, [c.tag], () => _exit(_instanceText(c, .of(c.kind, value))));
    }
    for (final r in sources._records.values) {
      _onTag(tag, [r.tag], () => _exit(_recordText(_unbox(value, r.kind))));
    }
    // The only remaining inhabitant is null.
    _exit(_text('null'));
  }

  /// [Equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16459-L16471)
  void _equalsBody() {
    final tags = _tags;

    final [a, b, ...] = _current.parameters;
    final present = _block();
    final absent = _block();
    _current.end = Branch(a, Edge(present.id), Edge(absent.id));
    _current = absent;
    _exit(_boolean(_define(_isZero(b))));
    _current = present;
    final both = _block(), missing = _block();
    _current.end = Branch(b, Edge(both.id), Edge(missing.id));
    _current = missing;
    _exit(_flag(false));
    _current = both;
    final left = _define(ValueTag(a, tags));
    final right = _define(ValueTag(b, tags));
    for (final (tag, kind) in _generalNumbers) {
      _onTag(left, [tag], () {
        final x = _define(FromGeneral(a, kind));
        for (final (other, k) in _generalNumbers) {
          _onTag(right, [other], () {
            final y = _define(FromGeneral(b, k));
            final MirOp equals = kind == k
                ? kind == Scalar.integer
                      ? WordEquals(x, y)
                      : DoubleEquals(x, y)
                : kind == Scalar.integer
                ? IntDoubleEquals(x, y)
                : IntDoubleEquals(y, x);
            _exit(_boolean(_define(equals)));
          });
        }
        _exit(_flag(false));
      });
    }
    _onTag(left, [tags.narrow, tags.wide], () {
      _onTag(
        right,
        [tags.narrow, tags.wide],
        () => _exit(
          _boolean(
            _define(
              StaticCall(stringEquals, [
                a,
                b,
              ], signature: stringSignatures[stringEquals]!),
            ),
          ),
        ),
      );
      _exit(_flag(false));
    });
    for (final c in _covered) {
      if (_sourceMember(c, '==') case final m?) {
        _onTag(left, [c.tag], () => _exit(_invoke(m, .of(c.kind, a), b)));
      }
    }
    for (final (:kind, :tag) in sources._records.values) {
      _onTag(left, [tag], () {
        _onTag(right, [tag], () {
          final x = _unbox(a, kind), y = _unbox(b, kind);
          _exit(_boolean(_equalFields(x, y)));
        });
        _exit(_flag(false));
      });
    }
    // Booleans and the remaining classes keep Object's identity.
    _exit(_boolean(_define(WordEquals(a, b))));
  }

  /// [Identity](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8567-L8618)
  void _identicalBody() {
    final tags = _tags;

    final [a, b, ...] = _current.parameters;
    final same = _block(), differ = _block();
    _current.end = Branch(
      _define(WordEquals(a, b)),
      Edge(same.id),
      Edge(differ.id),
    );
    _current = same;
    _exit(_flag(true));
    _current = differ;
    // Separate boxes for the same integer or binary64 bits are identical.
    final left = _define(ValueTag(a, tags));
    final right = _define(ValueTag(b, tags));
    for (final (tag, kind) in _generalNumbers) {
      _onTag(left, [tag], () {
        _onTag(
          right,
          [tag],
          () => _exit(
            _boolean(
              _define(
                WordEquals(
                  _define(FromGeneral(a, kind)),
                  _define(FromGeneral(b, kind)),
                ),
              ),
            ),
          ),
        );
        _exit(_flag(false));
      });
    }
    _exit(_flag(false));
  }
}
