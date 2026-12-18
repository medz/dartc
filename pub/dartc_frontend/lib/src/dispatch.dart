part of '../dartc_frontend.dart';

extension on LibraryMir {
  /// Calls through an unknown receiver still bind defaults, check covariance
  /// and propagate exceptions in the caller's mode, like any other call.
  MirFunction? _dispatcher(Declaration id) {
    final (op, bits) = _generalCalls[id]!;
    final signature = op == _toStringGeneral ? _oneWord : _twoWords;
    final count = signature.references.length + (bits == 0 ? 0 : 1);
    final f = _Builder(entry!, true, _request, this);
    f._current = f._block(count);
    if (bits != 0) {
      f._inherited = bits;
      f._exceptionOut = f._current.parameters.last;
    }
    try {
      if (op == _toStringGeneral) {
        f._toStringBody();
      } else if (op == _equalsGeneral) {
        f._equalsBody();
      } else {
        f._identicalBody();
      }
    } on _OutsideSlice {
      if (f.at case final at?) refusals[id] = at;
      return null;
    }
    signatures?[id] = count;
    return f._finish(id, signature: signature);
  }
}

extension on _Builder {
  ValueId _number(int n) => _define(IntLiteral(n));

  /// Continues in a block taken when [tags] include the [tag] value.
  void _test(ValueId tag, Iterable<int> tags, void Function() matched) {
    var hit = _number(0);
    for (final t in tags) {
      hit = _define(IntAdd(hit, _define(WordEquals(tag, _number(t)))));
    }
    final yes = _block(), no = _block();
    _current.end = Branch(hit, Edge(yes.id), Edge(no.id));
    _current = yes;
    matched();
    _current = no;
  }

  List<_Class> get _covered =>
      sources._generalClasses.toList()..sort((a, b) => a.tag.compareTo(b.tag));

  /// The source method [name] of [c], or null for the one in dart:core.
  ExecutableElement? _sourceMember(_Class c, String name) {
    final m = c.element.lookUpConcreteMethod(name, c.element.library);
    return m == null || m.library.isInSdk ? null : m;
  }

  ValueId _invoke(
    _Class c,
    ExecutableElement m,
    ValueId receiver, [
    ValueId? other,
  ]) {
    at = sources._bodyOf(m);
    if (other != null && !m.formalParameters.single.isCovariant) {
      // Both operands are non-null and Object accepts every such value.
      return _staticCall(m, [c.type, _Value.managed], [receiver, other]);
    }
    return _callMember(m, c.type, receiver, [
      if (other != null) (name: null, kind: _Value.managed, value: other),
    ]);
  }

  List<(int, Scalar)> get _numbers => [
    if (sources._generalScalars.contains(Scalar.integer))
      (_tags.integer, Scalar.integer),
    if (sources._generalScalars.contains(Scalar.floating))
      (_tags.floating, Scalar.floating),
  ];

  void _toStringBody() {
    final tags = _tags;

    final value = _current.parameters.first;
    final tag = _define(ValueTag(value, tags));
    ValueId text(String s) => _define(sources._string(s));
    _test(tag, [tags.narrow, tags.wide], () => _exit(value));
    for (final (type, kind, service) in [
      if (sources._generalScalars.contains(Scalar.integer))
        (tags.integer, Scalar.integer, integerString),
      if (sources._generalScalars.contains(Scalar.floating))
        (tags.floating, Scalar.floating, floatingString),
    ]) {
      _test(
        tag,
        [type],
        () => _exit(
          _define(
            StaticCall(service, [
              _define(FromGeneral(value, kind)),
            ], signature: stringSignatures[service]!),
          ),
        ),
      );
    }
    if (sources._generalScalars.contains(Scalar.boolean)) {
      _test(tag, [tags.boolean], () {
        final yes = _block(), no = _block();
        _current.end = Branch(
          _define(FromGeneral(value, .boolean)),
          Edge(yes.id),
          Edge(no.id),
        );
        _current = yes;
        _exit(text('true'));
        _current = no;
        _exit(text('false'));
      });
    }
    for (final c in _covered) {
      _test(tag, [c.tag], () {
        final m = _sourceMember(c, 'toString');
        if (m != null) {
          _exit(_invoke(c, m, value));
        } else if (c.element case final EnumElement e) {
          final index = _define(ReadField(value, 0));
          ValueId label(int i) => text('${e.name}.${e.constants[i].name}');
          final last = e.constants.length - 1;
          for (var i = 0; i < last; i++) {
            _test(index, [i], () => _exit(label(i)));
          }
          _exit(label(last));
        } else {
          _exit(text("Instance of '${c.element.name}'"));
        }
      });
    }
    // The only remaining inhabitant is null.
    _exit(text('null'));
  }

  /// [Equality](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L16459-L16471)
  void _equalsBody() {
    final tags = _tags;

    final [a, b, ...] = _current.parameters;
    final zero = _number(0);
    final present = _block();
    final absent = _block();
    _current.end = Branch(a, Edge(present.id), Edge(absent.id));
    _current = absent;
    _exit(_define(WordEquals(b, zero)));
    _current = present;
    final both = _block(), missing = _block();
    _current.end = Branch(b, Edge(both.id), Edge(missing.id));
    _current = missing;
    _exit(zero);
    _current = both;
    final left = _define(ValueTag(a, tags));
    final right = _define(ValueTag(b, tags));
    for (final (tag, kind) in _numbers) {
      _test(left, [tag], () {
        final x = _define(FromGeneral(a, kind));
        for (final (other, k) in _numbers) {
          _test(right, [other], () {
            final y = _define(FromGeneral(b, k));
            final MirOp equals = kind == k
                ? kind == Scalar.integer
                      ? WordEquals(x, y)
                      : DoubleEquals(x, y)
                : kind == Scalar.integer
                ? IntDoubleEquals(x, y)
                : IntDoubleEquals(y, x);
            _exit(_define(equals));
          });
        }
        _exit(zero);
      });
    }
    _test(left, [tags.narrow, tags.wide], () {
      _test(
        right,
        [tags.narrow, tags.wide],
        () => _exit(
          _define(
            StaticCall(stringEquals, [
              a,
              b,
            ], signature: stringSignatures[stringEquals]!),
          ),
        ),
      );
      _exit(zero);
    });
    for (final c in _covered) {
      if (_sourceMember(c, '==') case final m?) {
        _test(left, [c.tag], () => _exit(_invoke(c, m, a, b)));
      }
    }
    // Booleans and the remaining classes keep Object's identity.
    _exit(_define(WordEquals(a, b)));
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
    _exit(_number(1));
    _current = differ;
    // Separate boxes for the same integer or binary64 bits are identical.
    final left = _define(ValueTag(a, tags));
    final right = _define(ValueTag(b, tags));
    for (final (tag, kind) in _numbers) {
      _test(left, [tag], () {
        _test(
          right,
          [tag],
          () => _exit(
            _define(
              WordEquals(
                _define(FromGeneral(a, kind)),
                _define(FromGeneral(b, kind)),
              ),
            ),
          ),
        );
        _exit(_number(0));
      });
    }
    _exit(_number(0));
  }
}
