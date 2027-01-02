part of '../dartc_frontend.dart';

const _memoryLibrary = 'dartc:memory';

/// Whether `@heapless` marks [element].
bool _isHeapless(Element element) => element.annotations.any(
  (value) => switch (value.type) {
    InterfaceType(:final element) =>
      element.name == '_Heapless' && '${element.library.uri}' == _memoryLibrary,
    _ => false,
  },
);

extension on LibraryMir {
  /// The functions among [built], and those of C that are no leaves, that
  /// `@heapless` marks, and why one cannot be.
  Map<Declaration, String?> _heaplessAmong(Set<Declaration> built) {
    // Few programs have any, and the others need not read their annotations.
    if (!libraries.standard.any((l) => '${l.uri}' == _memoryLibrary)) {
      return const {};
    }
    return {
      for (final MapEntry(key: id, value: element) in declarations.entries)
        if (_isHeapless(element))
          if (_isNative(element))
            id: 'is a function of C that is no leaf'
          else if (built.contains(id))
            id:
                element == entry &&
                    !_commandSignature(element as TopLevelFunctionElement)
                ? 'takes what no command gets'
                : _heapFault(element),
    };
  }

  /// Why [element] needs the heap however it is written. Without objects among
  /// what it gets it can only meet constant ones.
  static String? _heapFault(ExecutableElement element) {
    if (element.isAsynchronous || element.isGenerator) return 'can suspend';
    final owner = element.enclosingElement;
    if (element is LocalFunctionElement) return 'is inside of another function';
    if (element is ConstructorElement && owner is! ExtensionTypeElement ||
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
    if (object == null) return null;
    final advice = _isForeignObject(object) ? '. Take a Pointer<$object>.' : '';
    return 'has a value of the type $object$advice';
  }

  /// Whether a value of [type] is some numbers and no object.
  static bool _isPlain(DartType type) => switch (type) {
    VoidType() || NeverType() => true,
    RecordType(:final fields) => fields.every((f) => _isPlain(f)),
    InterfaceType() =>
      _isWholePointer(type) ||
          type.isDartCoreInt ||
          type.isDartCoreDouble ||
          type.isDartCoreBool,
    _ => false,
  };
}

/// Whether the library of memory declares [element].
bool _isOfMemory(Element element) => '${element.library.uri}' == _memoryLibrary;

/// Whether the library of threads declares [element].
bool _isOfThreads(Element element) =>
    '${element.library.uri}' == 'dartc:thread';

/// Whether [element] makes a system call for `dartc:linux`. The numbers there
/// are for every program.
bool _entersLinux(Element element) =>
    element is! PropertyAccessorElement &&
    ('${element.library.uri}' == 'dartc:linux' ||
        _isPrimitive(element) && element.name == 'systemCall');

extension on LibraryMir {
  /// Refuses to use [element] if only the kernel of another system has it.
  void _checkKernel(Element element) {
    if ((machine.isDarwin || machine.isWindows) && _entersLinux(element)) {
      throw const _OutsideSlice();
    }
  }
}

extension on _Builder {
  /// A call of [target], which starts a thread. No isolate knows that, so the
  /// function that it runs has to be known here.
  _Typed _startThread(ExecutableElement target, Node node) {
    final [body, argument] = [for (final a in _arguments(node)) a.value];
    final function = _staticTarget(body) ?? (throw const _OutsideSlice());
    final code = _codeOf(_threadEntry(function));
    final thread = switch (target.name) {
      'start' => _callOwn('_startThread', const [], [code, argument]),
      _ => _primitive('openThread', [code, argument]),
    };
    return thread.typed(target.returnType);
  }

  /// What the thread enters for [target], with the address of the argument.
  Declaration _threadEntry(_Target target) {
    final Declaration(:library, :name) = target.routine.declaration;
    final id = Declaration(library: library, name: '$name of a thread');
    sources.entries[id] = (
      prototype: _takesWord,
      isolate: .current,
      heapless: .onThread,
    );
    _deferred(id, const [_Value.integer], _Value.integer, (f, words) {
      f._callFunction(f._functionObject(target, target.arguments, const []), [
        (name: null, value: f._primitive('loadInt64', words)),
      ], target.routine.returnType);
      return f._number(0);
    });
    return id;
  }
}
