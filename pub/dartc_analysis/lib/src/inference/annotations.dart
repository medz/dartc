part of '../inference.dart';

/// Annotations, each of which is a constant variable or a call of a constant
/// constructor.
/// [Reference](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L8361-L8400)
extension InferenceOfAnnotations on Inference {
  /// Looks at the annotations in [lists], which are directly in a library or a
  /// class.
  TypedBody inferAnnotations(List<Place> lists) {
    _function = _Function(modifiers: .none, wanted: TypeId.unknown);
    lists.forEach(_annotations);
    return body..finish();
  }

  /// Looks at the annotations of a [node] in a body.
  void _annotationsOf(Node node) => _annotations(_tree.annotations(node));

  void _annotations(Place list) {
    if (list == .none) return;
    final around = _isConstant;
    _isConstant = true;
    for (final node in _all(list)) {
      if (_tree.kind(node) == .create) {
        _infer(node, TypeId.unknown);
      } else {
        _annotationVariable(node);
      }
    }
    _isConstant = around;
  }

  void _annotationVariable(Node node) {
    final type = _tree.leftNode(node), local = _locals.meaning(type);
    if (local != .none) {
      body.setMeaning(node, Meaning.of(.local, local.index));
      return;
    }
    final id = _tree.rightPlace(type) == .none
        ? _annotated(node, type, _tree.rightName(node))
        : DeclarationId.none;
    final isVariable = switch (_declarations.kind(id)) {
      .constant => true,
      .variable => _declarations.modifiers(id).has(.isConst),
      _ => false,
    };
    if (!isVariable) {
      _fail(node, 'expected a constant variable or a constructor call');
    }
    body.setMeaning(node, Meaning.of(.static, id.index));
  }

  /// The declaration that an annotation without arguments names, or none.
  DeclarationId _annotated(Node node, Node type, NameId last) {
    DeclarationId named(NameId name) {
      final meaning = _meaningOf(type, name, .get);
      return meaning.kind == .static ? meaning.declaration : .none;
    }

    DeclarationId inside(DeclarationId owner, NameId name) =>
        _declarations.kind(owner).hasMembers ||
            _declarations.kind(owner) == .alias
        ? _staticIn(owner, name, .get)
        : .none;

    if (_tree.kind(type) != .prefixedType) {
      final id = named(_tree.leftName(type));
      return last == .none ? id : inside(id, last);
    }
    final names = _tree.leftPlace(type);
    final first = NameId(_tree.field(names, 0));
    final second = NameId(_tree.field(names, 1));
    if (_meaningOf(type, first, .get).kind != .prefix) {
      return last == .none ? inside(named(first), second) : .none;
    }
    final id = _program.scopes.findIn(
      _library,
      first,
      second,
      at: (_file, type),
    );
    return last == .none ? id : inside(id, last);
  }
}
