part of '../dartc_frontend.dart';

extension on LibraryMir {
  Declaration _request(ExecutableElement e, List<_Kind> args) {
    final id = _instance(e, args);
    signatures?[id] = args.length;
    if (_requested.add(id)) {
      declarations[id] = e;
      _representations(id, args, e, listParameters, scalarFunctions);
      _pending.add((id, args));
    }
    return id;
  }
}

/// The representations that [e] is built for with no caller here: those of
/// its declaration. Other parameters acquire theirs at ordinary call sites.
List<_Kind>? _declaredKinds(ExecutableElement e) {
  if (_valueType(e.returnType) == _Value.function) return null;
  final kinds = <_Kind>[];
  for (final p in e.formalParameters) {
    final kind = _valueType(p.type);
    if (kind == null || _specialized(kind) && kind != _Value.stringList) {
      return null;
    }
    kinds.add(kind);
  }
  return kinds;
}

extension on _Builder {
  /// A cast may observe the object returned even through a void result.
  /// [Function execution](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L12713-L12714)
  /// [Void](https://github.com/dart-lang/language/blob/6a254a68b6ef355ad4559b69dd8ed6893d9f3f3b/specification/dartLangSpec.tex#L22873-L22880)
  void _voidReturn(Expression expression) {
    final kind = _kind(expression);
    final result = _expression(expression);
    if (executable && _representable(kind)) {
      _exit(_toGeneral(result, kind));
    } else if (kind == _Value.integer) {
      // A library has no casts of general values that could observe it.
      _finishVoid();
    } else if (kind is _Instances ||
        kind == _Value.nullValue ||
        expression.staticType is VoidType) {
      _exit(result);
    } else {
      throw const _OutsideSlice();
    }
  }
}
