part of '../dartc_frontend.dart';

/// The parameters that hold references follow from the kinds a body was
/// specialized for: an object, or a function value whose context may be a
/// receiver or a packed receiver. Other contexts are frame addresses, which
/// the collector passes over.
CallSignature _callSignature(
  ExecutableElement element,
  List<_Kind> parameters, {
  required bool closed,
}) {
  // An open entry for general words returns its declared representation.
  final open = !closed && parameters.contains(_Value.managed);
  final references = {
    for (final (i, kind) in parameters.indexed)
      if (_referenceKind(kind) ||
          kind is _Invocation && kind.references.isNotEmpty ||
          kind == _Value.heapContext ||
          kind is _Functions ||
          kind is _WeakHandle ||
          kind is _ListOf ||
          kind == _Value.string)
        i,
  };
  final doubles = {
    for (final (i, kind) in parameters.indexed)
      if (kind == _Value.floating) i,
  };
  if (open) {
    return CallSignature(
      references: references,
      doubles: doubles,
      returnsDouble: _representation(element.returnType) == .floating,
      returnsReference: _representation(element.returnType) == .managed,
    );
  }
  final returnsDouble = _valueType(element.returnType) == _Value.floating;
  final recordResult = _recordWidth(element.returnType);
  final returnsReference =
      element is! ConstructorElement &&
      (element.returnType is VoidType ||
          _referenceResult(_resultKind(element, closed: closed)) ||
          _valueType(element.returnType) == _Value.function &&
              parameters.contains(_Value.heapContext));
  final recordParameters = {
    for (final (i, p) in element.formalParameters.indexed)
      if (_recordWidth(p.type) case final width when width != 0)
        i + (_hasReceiver(element) ? 1 : 0): width,
  };
  if (!returnsDouble &&
      recordResult == 0 &&
      references.isEmpty &&
      !returnsReference &&
      doubles.isEmpty &&
      recordParameters.isEmpty) {
    return const CallSignature();
  }
  return CallSignature(
    references: references,
    returnsReference: returnsReference,
    returnsDouble: returnsDouble,
    recordResult: recordResult,
    recordParameters: recordParameters,
    doubles: doubles,
  );
}

/// A kind whose word is a reference or a general value.
bool _referenceKind(_Kind kind) => kind is _Instances || kind == _Value.managed;

/// Results returned as one traced word.
bool _referenceResult(_Value? kind) => switch (kind) {
  _Value.instance ||
  _Value.weakHandle ||
  _Value.list ||
  _Value.stringList ||
  _Value.string ||
  _Value.nullValue ||
  _Value.managed ||
  _Value.object ||
  _Value.dynamicValue => true,
  _ => false,
};

/// The native entry supplies either no argument or the process argument list.
bool _commandSignature(TopLevelFunctionElement element) {
  final result = element.returnType;
  if (result is! VoidType && result is! DynamicType ||
      element.typeParameters.isNotEmpty) {
    return false;
  }
  return switch (element.formalParameters) {
    [] => true,
    [FormalParameterElement(isRequiredPositional: true, :final type)] =>
      _valueType(type) == .stringList,
    _ => false,
  };
}

bool _signature(
  ExecutableElement element,
  bool executable, {
  bool resultUnused = false,
}) =>
    (executable || !element.library.isInSdk) &&
    element.typeParameters.isEmpty &&
    (resultUnused ||
        const {
          _Value.integer,
          _Value.floating,
          _Value.boolean,
          _Value.instance,
          _Value.weakHandle,
        }.contains(_resultKind(element)) ||
        executable && _referenceResult(_resultKind(element)) ||
        _recordWidth(element.returnType) > 0 ||
        _valueType(element.returnType) == _Value.function ||
        element.returnType is VoidType) &&
    element.formalParameters.every(
      (p) =>
          (p.isRequired ||
              executable ||
              _int(p.type) ||
              _valueType(p.type) == .boolean) &&
          (switch (_valueType(p.type)) {
            .integer ||
            .floating ||
            .record ||
            .recordCallback ||
            .instance ||
            .invocation ||
            .dynamicValue => true,
            .function => true,
            null => false,
            _ => executable,
          }),
    );

/// The word [e] returns. A closed program returns a general word for a
/// type with no single representation.
_Value? _resultKind(ExecutableElement e, {bool closed = false}) {
  final value = _valueType(e.returnType);
  if (closed && (value == _Value.object || value == _Value.dynamicValue)) {
    return _Value.managed;
  }
  if (e is MethodElement &&
      (value == _Value.object || value == _Value.dynamicValue)) {
    return _Value.integer;
  }
  return value;
}
