part of '../dartc_frontend.dart';

extension on LibraryMir {
  /// The functions among [built] that `@heapless` marks, and why one cannot be.
  Map<Declaration, String?> _heaplessAmong(Set<Declaration> built) {
    // Few programs have any, and the others need not read their annotations.
    if (!libraries.standard.any((l) => '${l.uri}' == _memoryLibrary)) {
      return const {};
    }
    return {
      for (final id in built)
        if (declarations[id] case final element? when _isHeapless(element))
          id: _heapFault(element),
    };
  }

  static const _memoryLibrary = 'dartc:memory';

  static bool _isHeapless(Element element) => element.annotations.any(
    (value) => switch (value.type) {
      InterfaceType(:final element) =>
        element.name == '_Heapless' &&
            '${element.library.uri}' == _memoryLibrary,
      _ => false,
    },
  );

  /// Why [element] needs the heap however it is written. Without objects among
  /// what it gets it can only meet constant ones.
  static String? _heapFault(ExecutableElement element) {
    if (element.isAsynchronous || element.isGenerator) return 'can suspend';
    final owner = element.enclosingElement;
    if (element is LocalFunctionElement ||
        element is ConstructorElement && owner is! ExtensionTypeElement ||
        _hasReceiver(element) &&
            owner is! ExtensionTypeElement &&
            owner is! ExtensionElement) {
      return 'belongs to an object';
    }
    final types = [
      if (_hasReceiver(element)) (owner! as InstanceElement).thisType,
      for (final p in element.formalParameters) p.type,
      element.returnType,
    ];
    final object = types.where((type) => !_isPlain(type.erased)).firstOrNull;
    return object == null ? null : 'has a value of the type $object';
  }

  /// Whether a value of [type] is some numbers and no object.
  static bool _isPlain(DartType type) => switch (type) {
    VoidType() || NeverType() => true,
    RecordType(:final fields) => fields.every((f) => _isPlain(f)),
    InterfaceType() =>
      type.isDartCoreInt || type.isDartCoreDouble || type.isDartCoreBool,
    _ => false,
  };
}
