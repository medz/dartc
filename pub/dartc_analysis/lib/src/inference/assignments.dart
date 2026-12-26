part of '../inference.dart';

/// Where an assignment puts its value.
final class _Destination({
  /// The type of what is there before, or unknown if it is not asked for.
  final TypeId before = TypeId.unknown,

  /// The type of what can be put there.
  required final TypeId type,
  final LocalId local = .none,
});

extension on Inference {
  TypeId _assignment(Node node, TypeId context) {
    final around = _shorted;
    _shorted = null;
    var type = _assigned(node, context);
    if (_shorted case final shorted?) {
      _leaveIfNever(type);
      type = _types.nullable(type);
      _flow.now = _flow.join(_flow.now, shorted);
    }
    _shorted = around;
    return type;
  }

  TypeId _assigned(Node node, TypeId context) {
    final kind = _tree.kind(node), left = _tree.leftNode(node);
    final right = _tree.rightNode(node);
    final target = _destination(left, reads: kind != .assign);
    final wanted = _wanted(target);
    if (kind == .assign) {
      final type = _infer(right, wanted), answer = _answer;
      final coerced = _coerce(right, type, target.type);
      _write(target, coerced);
      if (target.local != .none) _keepCondition(target.local, answer);
      return _types.kind(type) == .dynamicType ? type : coerced;
    }
    if (kind == .assignIfNull) {
      final slot = _slot, own = target.before;
      final before = _flow.now.split, nonNull = _subtypes.nonNull(own);
      var present = _promoted(before, slot, nonNull, own);
      if (_subtypes.isAlwaysNull(own)) present = present.unreachable;
      _flow.now = _canBeNull(own) ? before : before.unreachable;
      final type = _infer(right, wanted);
      final coerced = _coerce(right, type, target.type);
      _write(target, coerced);
      _flow.now = _flow.join(_flow.now, present).unsplit;
      final isDynamic = _types.kind(type) == .dynamicType;
      return _oneOf([nonNull, isDynamic ? type : coerced], context);
    }
    if (kind.isIncrement) {
      final name = kind == .increment || kind == .incrementAfter
          ? _program.operators[Kind.add]!
          : _program.operators[Kind.subtract]!;
      final member = _find(node, target.before, name, .get);
      body.setMeaning(node, Meaning.member(member));
      final TypeId type;
      if (_isNumbers(target.before, member.id)) {
        type = _numberOf(target.before, _int);
      } else if (_types.kind(member.type) == .function) {
        // [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L17020-L17021)
        final shape = _types.shapeOf(member.type);
        _coerced(node, _int, shape.positional(0));
        type = shape.result;
      } else {
        type = member.type;
      }
      _write(target, _coerced(node, type, target.type));
      final isAfter = kind == .incrementAfter || kind == .decrementAfter;
      return isAfter ? target.before : type;
    }
    final operator =
        Kind.values[kind.index - Kind.assignOr.index + Kind.or.index];
    final name = _program.operators[operator]!;
    final type = _binary(node, target.before, name, right, wanted);
    _write(target, _coerced(node, type, target.type));
    return type;
  }

  /// The type that is wanted of a value for [target].
  TypeId _wanted(_Destination target) => target.local == .none
      ? target.type
      : _flow.typeOf(target.local.index, target.type);

  void _write(_Destination target, TypeId type) {
    if (target.local != .none) _flow.assign(target.local, type);
  }

  _Destination _destination(Node node, {required bool reads}) {
    final before = reads ? _read(node) : TypeId.unknown, slot = _slot;
    final target = _written(node, before, reads: reads);
    body.setType(node, reads ? before : target.type);
    _slot = slot;
    return target;
  }

  /// The type of a target that is read before it is set. What it is a part of
  /// is looked at only here.
  TypeId _read(Node node) {
    final type = _tree.kind(node) == .name
        ? _infer(node, TypeId.unknown)
        : _selector(node, TypeId.unknown);
    _flow.forgetCondition();
    return type;
  }

  _Destination _written(Node node, TypeId before, {required bool reads}) {
    final left = _tree.leftNode(node);
    switch (_tree.kind(node)) {
      case .name:
        final local = _locals.meaning(node);
        if (local != .none) {
          final type = _declaredType(node, local);
          if (_flow.whyUnwritable(local) case final why?) _fail(node, why);
          body.setWritten(node, Meaning.of(.local, local.index));
          return _Destination(before: before, type: type, local: local);
        }
        final name = _tree.leftName(node),
            meaning = _meaningOf(node, name, .set);
        if (meaning.kind == .static) return _static(node, before, meaning);
        return _member(node, before, _findOwn(node, name, .set));
      case .property || .nullProperty:
        final name = _tree.rightName(node);
        final isAware = _tree.kind(node) == .nullProperty;
        final named = _namedType(left);
        if (named != null) {
          final id = _staticIn(named.id, name, .set);
          return _static(node, before, Meaning.of(.static, id.index));
        }
        final prefixed = _behindPrefix(node, .set);
        if (prefixed != .none) {
          return _static(node, before, Meaning.of(.static, prefixed.index));
        }
        final member = _memberToSet(node, left, name, isAware, reads: reads);
        return _member(node, before, member);
      default:
        final isAware = _tree.kind(node) == .nullElement;
        final member = _memberToSet(
          node,
          left,
          .indexSet,
          isAware,
          reads: reads,
        );
        body.setWritten(node, Meaning.member(member));
        final type = _types.kind(member.type) == .function
            ? _types.shapeOf(member.type)
            : null;
        if (!reads) {
          final wanted = type?.positional(0) ?? TypeId.unknown;
          final index = _tree.rightNode(node);
          _coerce(index, _infer(index, wanted), wanted);
        }
        final value = type?.positional(1) ?? TypeId.dynamicType;
        return _Destination(before: before, type: value);
    }
  }

  _Destination _static(Node node, TypeId before, Meaning meaning) {
    if (meaning.index == 0) _fail(node, 'cannot assign to this');
    body.setWritten(node, meaning);
    final type = _program.members.typeOf(meaning.declaration);
    return _Destination(before: before, type: type);
  }

  _Destination _member(Node node, TypeId before, Member member) {
    body.setWritten(node, Meaning.member(member));
    if (_types.kind(member.type) == .never && member.kind == .dynamicMember) {
      return _Destination(before: before, type: TypeId.dynamicType);
    }
    return _Destination(before: before, type: member.type);
  }

  /// The member that sets a part of the value of [left]. That is looked at
  /// before if it [reads] the part.
  Member _memberToSet(
    Node node,
    Node left,
    NameId name,
    bool isAware, {
    required bool reads,
  }) {
    final extension = _extensionOf(left);
    if (extension != .none) {
      final applied = reads ? null : _extended(left, isAware: isAware);
      if (isAware && !reads) _aware(_types.nullable(applied!.type));
      final member = _program.lookup.memberOf(
        extension,
        body.arguments(left),
        name,
        _slotOf(name),
        _library,
      );
      if (!member.kind.isFound) {
        _fail(node, 'extension has no such setter');
      }
      return member;
    }
    var target = reads ? body.type(left) : _receiver(left, isAware: isAware);
    if (reads && isAware) target = _subtypes.nonNull(target);
    return _isSuper(left)
        ? _above(node, name, _slotOf(name))
        : _find(node, target, name, _slotOf(name));
  }

  /// `[]=` is called as a method is.
  Slot _slotOf(NameId name) => name == .indexSet ? .get : .set;

  /// The extension that is applied by its name, or none.
  DeclarationId _extensionOf(Node node) {
    if (_tree.kind(node) == .parenthesized) {
      return _extensionOf(_tree.leftNode(node));
    }
    if (_tree.kind(node) != .call) return .none;
    final id = _namedType(_tree.leftNode(node))?.id ?? DeclarationId.none;
    return _declarations.kind(id) == .extension ? id : .none;
  }
}
