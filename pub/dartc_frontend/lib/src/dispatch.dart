part of '../dartc_frontend.dart';

/// Services that a value of any class can need. Each program has its own.
const _equalsGeneral = (library: 'dartc:general', name: '==');
const _identicalGeneral = (library: 'dartc:general', name: 'identical');
const _toStringGeneral = (library: 'dartc:general', name: 'toString');
const _twoWords = CallSignature(references: {0, 1});
const _oneWord = CallSignature(references: {0}, returnsReference: true);

extension on LibraryMir {
  /// Calls through an unknown receiver still bind defaults, check covariance
  /// and propagate exceptions in the caller's mode, like any other call.
  MirFunction? _dispatcher(Declaration id) {
    final (op, bits) = _generalCalls[id]!;
    final signature = op == _toStringGeneral ? _oneWord : _twoWords;
    final count = signature.references.length + (bits == 0 ? 0 : 1);
    final f = _Builder(entry!, this);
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
  ValueId _generalCall(Declaration op, List<ValueId> args) {
    final bits = op == _identicalGeneral ? 0 : _catchBits;
    final id = bits == 0
        ? op
        : (library: op.library, name: '${op.name}.catch$bits');
    sources._generalCalls[id] = (op, bits);
    final signature = op == _toStringGeneral ? _oneWord : _twoWords;
    if (bits == 0) return _define(StaticCall(id, args, signature: signature));
    return _catching(id, args, signature, bits);
  }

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

  List<_Class> get _covered =>
      sources._generalClasses.toList()..sort((a, b) => a.tag.compareTo(b.tag));

  /// The source method [name] of [c], or null for the one in dart:core.
  ExecutableElement? _sourceMember(_Class c, String name) {
    final m = c.element.lookUpConcreteMethod(name, c.element.library);
    return m == null || m.library.isInSdk ? null : m;
  }

  _Typed _invoke(ExecutableElement m, _Typed receiver, [ValueId? other]) {
    at = sources._bodyOf(m);
    final operand = other == null ? null : _Typed.of(_Value.managed, other);
    if (operand != null && !m.formalParameters.single.isCovariant) {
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
    if (method != null) return _invoke(method, receiver);
    if (c.element case final EnumElement e) {
      return _selectByTag(
        e.constants.length,
        () => _define(ReadField(receiver.word, 0)),
        (i) => i,
        (lo, hi) =>
            hi == lo + 1 ? _text('${e.name}.${e.constants[lo].name}') : null,
      );
    }
    return _text("Instance of '${c.element.name}'");
  }

  void _toStringBody() {
    final tags = _tags;

    final value = _current.parameters.first;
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
      _onTag(tag, [c.tag], () => _exit(_instanceText(c, .of(c.type, value))));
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
        _onTag(left, [c.tag], () => _exit(_invoke(m, .of(c.type, a), b)));
      }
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
