part of '../dartc_frontend.dart';

/// Names a function of a library, with the [types] that stand for its type
/// parameters as a [_TypeWriter] says them.
final class _Recipe(
  final String library,
  final String owner,
  final String name,
  final List<List<String>> types, {
  required final int sort,
  required final bool isBody,
  required final int nth,

  /// The function of the source of that one which is meant, by how many come
  /// before it there, or -1 for that one itself.
  final int local = -1,
  final String? alias,
  final List<String>? inherited,
}) {
  /// The name of [e], or its place among the extensions of its library.
  static String ownerName(InstanceElement e) => e is ExtensionElement
      ? 'extension ${e.library.extensions.indexOf(e)}'
      : e.name ?? '';

  /// How to find [routine], or null if it takes more than this has.
  static _Recipe? of(_Routine routine) {
    final _Routine(:element, :alias, :inherited, :model) = routine;
    if (routine.place != null || routine.isForwarder) return null;
    Element root = element;
    while (root is LocalFunctionElement) {
      root = root.owner;
    }
    List<String> words(DartType type) => (_TypeWriter(model)..add(type)).words;
    return _Recipe(
      '${root.library!.uri}',
      switch (root.enclosingElement) {
        final InstanceElement owner => ownerName(owner),
        _ => '',
      },
      root.name ?? '',
      [for (final t in routine.shape) words(t)],
      sort: _TypeReader.sortOf(root),
      isBody: routine.isBody,
      nth: routine.nth,
      local: element is LocalFunctionElement ? element.nth : -1,
      alias: alias == null ? null : '${alias.library.uri} ${alias.name}',
      inherited: inherited == null ? null : words(inherited),
    );
  }
}

/// A function object of the last program.
final class _StoredTarget(
  /// Its type, or null where type parameters stand in it.
  final List<String>? type,
  final _Recipe? recipe,
  final List<String>? bound, {
  required final bool isOpened,
  required final bool comparesFields,
});

/// A box of the last program, and all kinds of records in it.
typedef _StoredBox = ({
  List<String> kind,
  List<String> made,
  String shape,
  List<int> values,
});

/// Writes types as words that mean the same in the next program.
final class _TypeWriter(final Model model) {
  final words = <String>[];

  /// The type parameters of the functions around what comes.
  final _own = <TypeParameterElement>[];

  /// The words of a kind. Those of a function tell its tag.
  void addKind(_Kind kind) {
    void classes(List<_Class> all) {
      words.add('${all.length}');
      for (final c in all) {
        add(c.shape);
      }
    }

    switch (kind) {
      case _Value():
        words.addAll(['value', '${kind.index}']);
      case _Numbers(:final none, :final integer, :final floating):
        words.addAll(['numbers', '$none', '$integer', '$floating']);
      case _Instances():
        words.addAll(['instances', '${kind.nullable}', '${kind.isOwn}']);
        classes(kind.classes);
        words.add('${kind.types.length}');
        kind.types.forEach(add);
      case _Functions(:final type, :final targets, :final nullable):
        words.addAll(['functions', '$nullable', '${type != null}']);
        if (type != null) return add(type);
        words.add('${targets.length}');
        words.addAll([for (final t in targets) '${t.tag}']);
      case _Record(:final positional, :final names, :final fields):
        words.addAll([
          'fields',
          '${kind.nullable}',
          '$positional',
          '${names.length}',
          ...names,
        ]);
        fields.forEach(addKind);
      case _Lanes(:final cls):
        words.add('lanes');
        add(cls.shape);
      case _Late(:final value):
        words.add('late');
        addKind(value);
      case _Box(:final held):
        words.add('held');
        addKind(held);
      case _Storage(:final item, :final held):
        words.add('slots');
        addKind(item);
        addKind(held);
      case _Suspended(:final passed, :final result):
        words.add('suspended');
        addKind(passed);
        addKind(result);
      case _Memory(:final type, :final nullable):
        words.addAll(['memory', '${type.index}', '$nullable']);
      default:
        words.add('unknown ${kind.key}');
    }
  }

  void add(DartType type) {
    for (final (name, own) in [
      ('some', model.someType),
      ('other', model.otherType),
    ]) {
      if (type == own || type.plain == own) {
        return words.add(type == own ? name : '$name?');
      }
    }
    if (type.plain == model.anyType) {
      return words.add(type.isNullable ? 'any?' : 'any');
    }
    final sort = type.isNullable ? '?' : '';
    switch (type) {
      case DynamicType():
        words.add('dynamic');
      case VoidType():
        words.add('void');
      case NeverType():
        words.add('never');
      case InterfaceType(:final element, :final typeArguments):
        words.addAll([
          'class$sort',
          '${element.library.uri}',
          element.name,
          '${typeArguments.length}',
        ]);
        typeArguments.forEach(add);
      case RecordType(:final positionalFields, :final namedFields):
        words.addAll([
          'record$sort',
          '${positionalFields.length}',
          '${namedFields.length}',
          for (final f in namedFields) f.name!,
        ]);
        for (final f in positionalFields) {
          add(f.type);
        }
        for (final f in namedFields) {
          add(f.type);
        }
      case FunctionType(:final formalParameters, :final returnType):
        final own = type.typeParameters;
        words.addAll([
          'function$sort',
          '${own.length}',
          '${formalParameters.length}',
        ]);
        _own.addAll(own);
        for (final p in own) {
          add(p.bound);
        }
        for (final p in formalParameters) {
          words.add('${p.isRequired ? '!' : ''}${p.isNamed ? p.name : ''}');
          add(p.type);
        }
        add(returnType);
        _own.length -= own.length;
      case TypeParameterType(:final element) when _own.contains(element):
        words.addAll(['own$sort', '${_own.lastIndexOf(element)}']);
      default:
        words.add('unknown ${type.key}');
    }
  }
}

/// Reads what a [_TypeWriter] wrote.
final class _TypeReader(final LibraryMir sources) {
  Model get model => sources.model;
  late final _libraries = {
    for (final l in [...sources.libraries.own, ...sources.libraries.standard])
      '${l.uri}': l,
  };
  final _classes = <(String, String), InterfaceElement?>{};
  late List<String> _words;
  int _at = 0;

  DartType read(List<String> words) {
    _words = words;
    _at = 0;
    return _next();
  }

  /// The kind that [words] tell.
  _Kind readKind(List<String> words) {
    _words = words;
    _at = 0;
    return _kind();
  }

  _Kind _kind() {
    bool flag() => _word() == 'true';
    int number() => int.parse(_word());
    List<T> all<T>(T Function() one) => [
      for (var i = number(); i > 0; i--) one(),
    ];
    InterfaceType type() => _next() as InterfaceType;
    _Class cls() => sources._objects.at(type());
    switch (_word()) {
      case 'value':
        return _Value.values[number()];
      case 'numbers':
        return _Numbers(none: flag(), integer: flag(), floating: flag());
      case 'instances':
        final nullable = flag(), isOwn = flag();
        final classes = all(cls)..sort((a, b) => a.tag.compareTo(b.tag));
        return _Instances(
          classes,
          types: all(type),
          nullable: nullable,
          isOwn: isOwn,
        );
      case 'functions':
        final nullable = flag();
        if (flag()) {
          return _Functions(const [], type: _next(), nullable: nullable);
        }
        final tags = all(number), words = _words, at = _at;
        final targets = [
          // No value is one that is gone.
          for (final tag in tags) ?sources._storedTarget(tag),
        ];
        if (targets.isEmpty && tags.isNotEmpty) throw NeedsWhole('no function');
        _words = words;
        _at = at;
        return _Functions(targets, nullable: nullable);
      case 'fields':
        final nullable = flag(), positional = number(), names = all(_word);
        return _Record(positional, names, [
          for (var i = positional + names.length; i > 0; i--) _kind(),
        ], nullable: nullable);
      case 'lanes':
        return _Lanes(cls());
      case 'late':
        return _Late(_kind());
      case 'held':
        return _Box(_kind());
      case 'slots':
        return _Storage(_kind(), _kind());
      case 'suspended':
        return _Suspended(_kind(), _kind());
      case 'memory':
        return _Memory(_MemoryType.values[number()], nullable: flag());
      case final word:
        throw NeedsWhole('kind $word');
    }
  }

  String _word() => _words[_at++];

  DartType _next() {
    final word = _word(), isNullable = word.endsWith('?');
    final type = switch (isNullable
        ? word.substring(0, word.length - 1)
        : word) {
      'some' => model.someType,
      'other' => model.otherType,
      'any' => model.anyType,
      'dynamic' => model.dynamicType,
      'void' => model.voidType,
      'never' => model.neverType,
      'class' => _class(),
      'record' => _record(),
      'function' => _function(),
      'own' => model.type(model.types.variable(_own[int.parse(_word())])),
      _ => throw NeedsWhole('type $word'),
    };
    return isNullable ? type.orNull : type;
  }

  /// The type that [words] tell, or null if it has a class that is gone or one of
  /// [except].
  DartType? find(List<String> words, {required Set<String> except}) {
    return declares(words, except: except) ? read(words) : null;
  }

  /// Whether the program has all classes in [words] but for those in [except].
  bool declares(List<String> words, {required Set<String> except}) {
    for (var i = 0; i + 2 < words.length; i++) {
      if (words[i] != 'class' && words[i] != 'class?') continue;
      if (except.contains('${words[i + 1]} ${words[i + 2]}')) return false;
      if (!_declares(words[i + 1], words[i + 2])) return false;
    }
    return true;
  }

  bool _declares(String uri, String name) => _find(uri, name) != null;

  InterfaceElement? _find(String uri, String name) =>
      _classes[(uri, name)] ??= [
        for (final e in _libraries[uri]?.declarations ?? const <Element>[])
          if (e is InterfaceElement && e.name == name) e,
      ].firstOrNull;

  InterfaceElement _classOf(String uri, String name) =>
      _find(uri, name) ?? (throw NeedsWhole('no class $uri $name'));

  static int sortOf(Element e) => switch (e) {
    PropertyInducingElement() => 4,
    GetterElement() => 1,
    SetterElement() => 2,
    ConstructorElement() => 3,
    _ => 0,
  };

  /// The function that [recipe] names, or null if there is none any more.
  _Routine? routine(_Recipe recipe) {
    final _Recipe(:library, :owner, :name, :sort) = recipe;
    final within = [
      for (final e in _libraries[library]?.declarations ?? const <Element>[])
        if (owner.isNotEmpty &&
            e is InstanceElement &&
            _Recipe.ownerName(e) == owner) ...[
          ...e.members,
          if (e is InterfaceElement) ?e.getConstructor(name),
        ] else if (owner.isEmpty)
          e,
    ];
    final found = [
      for (final e in within)
        for (final f in <Element>[
          if (e is ExecutableElement || sort == 4) e,
          if (e is PropertyInducingElement) ...[e.getter, ?e.setter],
        ])
          if (f.name == name && sortOf(f) == sort) f,
    ].firstOrNull;
    if (found == null) return null;
    final e = recipe.local < 0
        ? found as ExecutableElement
        : switch (found) {
            final ExecutableElement e => e.source,
            final e => (e as PropertyInducingElement).source,
          }.functions.values.elementAtOrNull(recipe.local);
    if (e == null) return null;
    final parameters = _Routine._parametersOf(e);
    final alias = switch (recipe.alias?.split(' ')) {
      [final uri, final name] => [
        for (final e in _libraries[uri]?.declarations ?? const <Element>[])
          if (e is TypeAliasElement && e.name == name) e,
      ].firstOrNull,
      _ => null,
    };
    // Other parameters than it had.
    if (recipe.types.length > parameters.length && alias == null) return null;
    return _Routine(
      e,
      ownTypes(parameters, [for (final t in recipe.types) read(t)]),
      isBody: recipe.isBody,
      nth: recipe.nth,
      alias: alias,
      inherited: switch (recipe.inherited) {
        final words? => read(words) as FunctionType,
        null => null,
      },
    );
  }

  InterfaceType _class() {
    final element = _classOf(_word(), _word());
    final count = int.parse(_word());
    return element.instantiate([for (var i = 0; i < count; i++) _next()]);
  }

  final _own = <VariableId>[];

  FunctionType _function() {
    final count = int.parse(_word()), parameters = int.parse(_word());
    final types = model.types;
    final first = types.addVariables([
      for (var i = 0; i < count; i++) model.program.names.add('T$i'),
    ]);
    _own.addAll([for (var i = 0; i < count; i++) VariableId(first.index + i)]);
    for (final p in _own.skip(_own.length - count).toList()) {
      types.setBound(p, _next().id);
    }
    final type = _plainFunction(parameters);
    _own.length -= count;
    return count == 0
        ? type
        : model.type(types.generalize(type.id, first, count)) as FunctionType;
  }

  FunctionType _plainFunction(int parameters) {
    final positional = <TypeId>[], named = <NamedType>[];
    var required = 0;
    for (var i = parameters; i > 0; i--) {
      final word = _word(),
          type = _next().id,
          isRequired = word.startsWith('!');
      final name = isRequired ? word.substring(1) : word;
      if (name.isEmpty) {
        positional.add(type);
        if (isRequired) required++;
      } else {
        named.add(
          NamedType(
            model.program.names.add(name),
            type,
            isRequired: isRequired,
          ),
        );
      }
    }
    return model.type(
      model.types.function(
        _next().id,
        positional: positional,
        required: required,
        named: named,
      ),
    ) as FunctionType;
  }

  RecordType _record() {
    final positional = int.parse(_word()), named = int.parse(_word());
    final names = [for (var i = 0; i < named; i++) _word()];
    return model.recordType(
      [for (var i = 0; i < positional; i++) _next()],
      {for (final name in names) name: _next()},
    );
  }
}
