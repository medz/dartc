part of '../dartc_frontend.dart';

/// Which parameters are worth a body for each function that they can be.
extension on LibraryMir {
  /// Whether the function of [p] calls the argument, or passes it on to where
  /// it can be called. One that is only kept is called through its type later,
  /// so knowing it here would only make copies of the body.
  bool _isCalled(FormalParameterElement p) {
    if (isSeparate) return false;
    final base = p;
    if (_called[base] case final known?) return known;
    final owner = base.enclosingElement;
    // A function that only its type names is not known here either.
    if (owner is! ExecutableElement) return false;
    // A cycle that only passes it around does not call it.
    _called[base] = false;
    return _called[base] = _mayCall(owner, base);
  }

  bool _mayCall(ExecutableElement owner, FormalParameterElement p) {
    if (owner is ConstructorElement) {
      if (p.above case final above? when _isCalled(above)) return true;
      if (owner.redirectedConstructor case final next?) {
        final i = owner.formalParameters.indexOf(p);
        return p.isNamed || _isCalled(next.formalParameters[i]);
      }
    } else if (owner.body.isNone) {
      return true;
    }
    final calls = _ParameterCalls(p, this, owner.source);
    if (owner is ConstructorElement) owner.initializers.forEach(calls.see);
    if (!owner.body.isNone) calls.see(owner.body);
    return calls.found;
  }
}

/// Looks for calls of [_parameter], also in functions that capture it.
final class _ParameterCalls(
  final FormalParameterElement _parameter,
  final LibraryMir _sources,
  final Source source,
) {
  bool found = false;

  bool _isIt(Node node) => switch (source.kind(node)) {
    .name => source.localAt(node) == _parameter,
    .parenthesized || .asType || .notNull => _isIt(source.left(node)),
    .incrementAfter || .decrementAfter => _isIt(source.left(node)),
    _ => false,
  };

  void see(Node node) {
    final kind = source.kind(node), left = source.left(node);
    if (kind == .call) {
      found |=
          _isIt(left) ||
          (source.kind(left) == .property ||
                  source.kind(left) == .nullProperty) &&
              source.meant(left) is! GetterElement &&
              _isIt(source.left(left));
    }
    if (!found && (kind == .call || kind == .create)) _passed(node);
    if (!found && (kind == .superInitializer || kind == .thisInitializer)) {
      _passed(node);
    }
    if (!found) eachPart(source.tree, node, see);
  }

  /// Looks at what the call [node] passes the parameter on to. One that goes on
  /// by its name counts as kept.
  void _passed(Node node) {
    final values = source.values(node);
    if (!values.any(_isIt)) return;
    final others = _calleeOf(node)?.formalParameters.where((p) => !p.isNamed);
    if (others == null) return;
    final positional = values.where((v) => source.kind(v) != .named);
    for (final (i, value) in positional.indexed) {
      final taken = _isIt(value) ? others.elementAtOrNull(i) : null;
      if (taken != null && _sources._isCalled(taken)) found = true;
    }
  }

  ExecutableElement? _calleeOf(Node node) {
    if (source.isCreation(node)) {
      return source.constructor(
        node,
        source.model.promoteToNonNull(source.type(node)) as InterfaceType,
      );
    }
    final e =
        source.meant(node) ??
        (source.kind(node) == .call ? source.meant(source.left(node)) : null);
    return e is ExecutableElement && e is! PropertyAccessorElement ? e : null;
  }
}
