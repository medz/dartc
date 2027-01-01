part of '../dartc_frontend.dart';

/// What each declaration of a source shows to others, by its name: all of its
/// text but the bodies of functions. A constructor keeps its body, since that
/// tells which of its parameters it changes.
Map<String, String> _outlineOf(Uint8List source) {
  final tokens = Tokens()..scan(source), result = <String, String>{};
  String text(int from, int to) => String.fromCharCodes(source, from, to);
  int after(int at) => switch (tokens.kind(at)) {
    .openBrace || .openParen || .openBracket || .stringHead =>
      tokens.closing(at) + 1,
    _ => at + 1,
  };

  /// The declarations from the token [at] up to [end], in the class [owner].
  void members(int at, int end, String owner) {
    while (at < end) {
      final first = at;
      String? name;
      var isClass = false, isSet = false, hasInitializers = false;
      int? body;
      scan:
      while (at < end) {
        switch (tokens.kind(at)) {
          case .semicolon:
            at++;
            break scan;
          case .assign when hasInitializers:
            at++;
          case .colon when owner.isNotEmpty && name != null:
            hasInitializers = true;
            at++;
          case .openBrace
              when hasInitializers && !_endsValue(tokens.kind(at - 1)):
            at = after(at);
          case .assign:
            name ??= _wordBefore(tokens, source, at, first);
            while (at < end && tokens.kind(at) != .semicolon) {
              at = after(at);
            }
            continue;
          case .arrow:
            name ??= _wordBefore(tokens, source, at, first);
            body = at;
            while (at < end && tokens.kind(at) != .semicolon) {
              at = after(at);
            }
            at++;
            break scan;
          case .openBrace when isClass && owner.isEmpty:
            final close = tokens.closing(at), own = name ?? '';
            result['$own{'] = text(tokens.start(first), tokens.start(at));
            members(at + 1, close, own.isEmpty ? '${first}' : own);
            at = close + 1;
            name = null;
            body = -1;
            break scan;
          case .openBrace:
            name ??= _wordBefore(tokens, source, at, first);
            body = at;
            at = tokens.closing(at) + 1;
            break scan;
          case .classWord || .mixinWord || .enumWord || .extensionWord
              when owner.isEmpty && !isClass && name == null:
            isClass = true;
            at++;
          case .setWord:
            isSet = true;
            at++;
          case .openParen:
            name ??= _wordBefore(tokens, source, at, first);
            at = after(at);
          case .identifier when isClass && name == null:
            name = text(tokens.start(at), tokens.end(at));
            at++;
          default:
            at = after(at);
        }
      }
      if (body == -1) continue;
      name ??= _wordBefore(tokens, source, at - 1, first) ?? '';
      final isMade =
          owner.isNotEmpty &&
          (name == owner || _isNamed(tokens, source, first, at, owner));
      final end_ = body == null || isMade
          ? tokens.start(at - 1) + 1
          : tokens.start(body);
      final key = '$owner.$name${isSet ? '=' : ''}';
      final kind = body == null ? 'v' : isMade ? 'c' : 'f';
      result['$kind $key'] =
          '${result['$kind $key'] ?? ''}${text(tokens.start(first), end_)}';
    }
  }

  members(0, tokens.length - 1, '');
  return result;
}

/// Whether [kind] can end a value, so that a brace behind it starts a body.
bool _endsValue(Token kind) =>
    kind.isName ||
    const {
      Token.closeParen,
      Token.closeBracket,
      Token.closeBrace,
      Token.integer,
      Token.hexadecimal,
      Token.floating,
      Token.string,
      Token.stringTail,
      Token.nullWord,
      Token.trueWord,
      Token.falseWord,
      Token.thisWord,
      Token.not,
    }.contains(kind);

/// Whether the declaration from the token [first] up to [end] starts as a named
/// constructor of [owner].
bool _isNamed(Tokens tokens, Uint8List source, int first, int end, String owner) {
  for (var i = first; i + 1 < end; i++) {
    final kind = tokens.kind(i);
    if (kind == .openParen || kind == .assign) return false;
    if (kind.isName && tokens.kind(i + 1) == .period) {
      return String.fromCharCodes(source, tokens.start(i), tokens.end(i)) ==
          owner;
    }
  }
  return false;
}

/// The word right before the token [at], behind type arguments or not.
String? _wordBefore(Tokens tokens, Uint8List source, int at, int first) {
  var depth = 0;
  for (var i = at - 1; i >= first; i--) {
    final kind = tokens.kind(i);
    if (kind == .greater) depth++;
    if (depth == 0 && kind.index >= Token.identifier.index) {
      final word = String.fromCharCodes(source, tokens.start(i), tokens.end(i));
      if (word != 'async' && word != 'sync') return word;
    }
    if (kind == .less) depth--;
  }
  return null;
}

/// What is different in a program that is built again.
final class _Changes(
  /// The libraries whose functions are translated again.
  final Set<String> touched,

  /// The names of members of classes whose declarations look different from
  /// outside. What chooses among classes goes by them.
  final Set<String> names,

  /// All declarations that do, each with its library and class.
  final Set<String> members,
);

/// Tells that only the whole program answers what a function asks.
final class NeedsWhole(final String why) implements Exception;

/// What the last program was, by names and numbers that last.
final class _Stored(
  final Map<String, List<Tree>> trees,
  final Set<String> world,
  final ProgramFacts facts,

  /// The members that no object can be the receiver of.
  final Set<Declaration> idle,

  /// The classes of the objects, by what [_TypeWriter] says of each.
  final List<List<String>> classes,

  /// How to ask for the instances of generic functions.
  final Map<Declaration, _Recipe> recipes,
);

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
});

/// Writes types as words that mean the same in the next program.
final class _TypeWriter(final Model model) {
  final words = <String>[];

  void add(DartType type) {
    if (type == model.someType) return words.add('some');
    if (type == model.otherType) return words.add('other');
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
      case FunctionType(:final formalParameters, :final returnType)
          when type.typeParameters.isEmpty &&
              formalParameters.every((p) => p.isRequiredPositional):
        words.addAll(['function$sort', '${formalParameters.length}']);
        add(returnType);
        for (final p in formalParameters) {
          add(p.type);
        }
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
  final _classes = <(String, String), InterfaceElement>{};
  late List<String> _words;
  int _at = 0;

  DartType read(List<String> words) {
    _words = words;
    _at = 0;
    return _next();
  }

  String _word() => _words[_at++];

  DartType _next() {
    final word = _word(), isNullable = word.endsWith('?');
    final type = switch (isNullable ? word.substring(0, word.length - 1) : word) {
      'some' => model.someType,
      'other' => model.otherType,
      'any' => model.anyType,
      'dynamic' => model.dynamicType,
      'void' => model.voidType,
      'never' => model.neverType,
      'class' => _class(),
      'record' => _record(),
      'function' => _function(),
      _ => throw NeedsWhole('type $word'),
    };
    return isNullable ? type.orNull : type;
  }

  InterfaceElement _classOf(String uri, String name) =>
      _classes[(uri, name)] ??= [
        for (final e in _libraries[uri]?.declarations ?? const <Element>[])
          if (e is InterfaceElement && e.name == name) e,
      ].firstOrNull ?? (throw NeedsWhole('no class $uri $name'));

  static int sortOf(ExecutableElement e) => switch (e) {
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
        if (owner.isNotEmpty && e is InstanceElement && e.name == owner)
          ...[...e.members, if (e is InterfaceElement) ?e.getConstructor(name)]
        else if (owner.isEmpty)
          e,
    ];
    final found = [
      for (final e in within)
        for (final f in [
          if (e is ExecutableElement) e,
          if (e is PropertyInducingElement) ...[e.getter, ?e.setter],
        ])
          if (f.name == name && sortOf(f) == sort) f,
    ].firstOrNull;
    return found == null
        ? null
        : _Routine(
            found,
            ownTypes(_Routine._parametersOf(found), [
              for (final t in recipe.types) read(t),
            ]),
            isBody: recipe.isBody,
            nth: recipe.nth,
          );
  }

  InterfaceType _class() {
    final element = _classOf(_word(), _word());
    final count = int.parse(_word());
    return element.instantiate([for (var i = 0; i < count; i++) _next()]);
  }

  FunctionType _function() {
    final count = int.parse(_word()), result = _next();
    return model.functionType(result, [
      for (var i = 0; i < count; i++) _next(),
    ]);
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

extension LibraryMirStored on LibraryMir {
  static Map<String, List<Tree>> _treesOf(LibrarySources libraries) => {
    for (final l in [...libraries.own, ...libraries.standard])
      '${l.uri}': [for (final f in l.file.files) f.tree],
  };

  /// What changed since [old].
  _Changes _changesSince(_Stored old) {
    final now = _treesOf(libraries);
    if (now.length != old.trees.length) throw NeedsWhole('libraries');
    final touched = <String>{}, names = <String>{}, members = <String>{};
    var isSeen = false;
    now.forEach((uri, trees) {
      final before = old.trees[uri];
      if (before == null || before.length != trees.length) {
        throw NeedsWhole('library $uri');
      }
      for (final (i, tree) in trees.indexed) {
        if (identical(tree, before[i])) continue;
        touched.add(uri);
        final a = _outlineOf(before[i].source), b = _outlineOf(tree.source);
        for (final key in {...a.keys, ...b.keys}) {
          if (a[key] == b[key]) continue;
          isSeen = true;
          final isNew = a[key] == null, name = key.split('.').last;
          if (!key.startsWith('f ') && !(isNew && key.startsWith('v .'))) {
            // A new class matters once there are objects of it.
            final owner = key.substring(key.indexOf(' ') + 1).split('.').first;
            if (a.containsKey('$owner{')) throw NeedsWhole('class: $key');
            if (!isNew) throw NeedsWhole('declaration: $key');
          } else {
            final plain = name.replaceAll('=', '');
            final owner = key.substring(key.indexOf(' ') + 1).split('.').first;
            if (owner.isNotEmpty) {
              names.add(plain.startsWith('_') ? '$uri $plain' : plain);
            }
            if (!isNew) members.add('$uri $owner.$plain');
          }
        }
      }
    });
    if (isSeen) {
      final users = <Library, List<Library>>{};
      for (final l in libraries.own) {
        for (final i in [...l.file.imports, ...l.file.exports]) {
          (users[i.library] ??= []).add(l.file);
        }
      }
      final next = [
        for (final l in libraries.own)
          if (touched.contains('${l.uri}')) l.file,
      ];
      while (next.isNotEmpty) {
        for (final user in users[next.removeLast()] ?? const <Library>[]) {
          if (touched.add('${user.uri}')) next.add(user);
        }
      }
    }
    return _Changes(touched, names, members);
  }

  /// All that functions which are only made at the end follow from, as names.
  Set<String> _worldOf() => {
    for (final c in _objects.created) 'class ${c.tag}',
    for (final t in _closures.targets) 'function ${t.tag}',
    for (final tag in _closures.opened.keys) 'opened $tag',
    for (final k in _closures.shows) 'shown ${k.key}',
    for (final k in _generalKinds) 'general ${k.key}',
    for (final s in _generalScalars) 'scalar $s',
    for (final k in _runtimeTypes.keys) 'type $k',
    for (final k in _boxes.keys) 'box $k',
    for (final MapEntry(:key, :value) in _reached.entries)
      for (final t in value.types)
        if (isExact(t)) 'reached ${key.owner?.name} ${key.name} ${t.key}',
    for (final e in entries.keys) 'entry $e',
    for (final id in _constants.made.values) 'made ${id.name}',
    for (final s in _typesShown) 'typesShown $s',
    for (final (name, isSo) in [
      ('readsTraces', readsTraces),
      ('servesHandles', servesHandles),
      ('receivesFromC', receivesFromC),
      ('startsIsolates', startsIsolates),
      ('endsIsolates', endsIsolates),
      ('readsNames', _readsNames),
      ('testsTypes', _testsTypes),
      ('makesTypes', _makesTypes),
      ('namesGeneric', _namesGenericFunctions),
      ('namesFutureOr', _namesFutureOr),
      ('asksRecords', _asksRecords),
      ('redirectsPrint', _redirectsPrint),
      ('general', _general != null),
      ('imports', _imports.isNotEmpty),
      ('failures', false),
    ])
      if (isSo) name,
  };

  /// The program after [changes], with what [old] has of all others. Throws
  /// [NeedsWhole] if more than the functions of those libraries follows.
  MirProgram _partly(Declaration root, _Stored old, _Changes changes) {
    final kept = numbering!._functions, stale = <Declaration>{};
    if (changes.names.isNotEmpty || changes.members.isNotEmpty) {
      final words = RegExp(
        '(?:method|call|etter) '
        '(?:${changes.names.map(RegExp.escape).join('|')})\\[',
      );
      for (final MapEntry(key: id, :value) in kept.entries) {
        // Those of the libraries begin in the same way.
        if (!id.library.startsWith('dartc:') ||
            id.library.startsWith('dartc:_')) {
          continue;
        }
        if (changes.names.isNotEmpty && words.hasMatch(id.name) ||
            value.callees.any(
              (c) =>
                  changes.touched.contains(c.library) &&
                  changes.members.contains(_memberOf(c)),
            )) {
          stale.add(id);
        }
      }
    }
    changes.touched.forEach(_allOf);
    if (changes.touched.contains('${entry!.library.uri}')) {
      final main = _Routine(entry!, const []);
      if (_commandSignature(entry!)) {
        _request(main, _entryKinds(entry!)!);
      } else {
        // Only for the call that it has.
        _complete(_startOf(main));
      }
    }
    final bodies = <Declaration, BuiltFunction>{}, reached = <Declaration>{};
    final reader = _TypeReader(this);
    var isLoaded = false;
    void load() {
      if (isLoaded) return;
      isLoaded = true;
      for (final words in old.classes) {
        _objects.create(_objects.at(reader.read(words) as InterfaceType));
      }
    }

    final asked = <_Target>{};
    var hasMembers = false;
    final next = [root], made = <Declaration>{};
    final from = <Declaration, Declaration>{};
    // What only a function that comes later declares.
    final later = <Declaration>{};
    while (true) {
      if (next.isEmpty) {
        final again = [
          for (final i in _waiting)
            if (made.contains(i.id) && !old.idle.contains(i.id)) i.id,
        ];
        _waiting.clear();
        again.addAll(
          later.where(
            (id) => _instances.containsKey(id) || _deferred.containsKey(id),
          ),
        );
        if (again.isEmpty) {
          var isMore = false;
          // A closure that only such functions call comes from its object.
          for (final t in _closures.targets.toList()) {
            final routine = t.routine;
            if (routine.element is! LocalFunctionElement ||
                !changes.touched.contains('${routine.library.uri}') ||
                !asked.add(t)) {
              continue;
            }
            final limits = _limitsOf(routine).skip(1);
            if (limits.contains(null)) continue;
            _request(routine, [
              _Functions([t]),
              for (final k in limits) k!,
            ]);
            isMore = true;
          }
          if (isMore) continue;
          for (final id in later) {
            if (old.recipes[id] case final recipe? when made.add(id)) {
              final routine = reader.routine(recipe);
              if (routine == null) continue;
              final limits = _limitsOf(routine);
              if (limits.contains(null)) continue;
              _request(routine, [for (final k in limits) k!]);
              isMore = true;
            }
          }
          if (isMore) continue;
          // What declares a closure can be out of the program by now.
          for (final id in later) {
            final parts = id.name.split('.closure@');
            for (final (n, _) in parts.skip(1).indexed) {
              final around = parts.take(n + 1).join('.closure@');
            for (final i in _instances.values.toList()) {
              if (i.body != null ||
                  i.id.library != id.library ||
                  !i.id.name.startsWith(around)) {
                continue;
              }
              i.waits = false;
              i.body = _packed(_build(i, false));
              isMore = true;
            }
            }
          }
          if (isMore) continue;
          if (!hasMembers) {
            hasMembers = true;
            load();
            _ownMembers(changes.touched);
            continue;
          }
          break;
        }
        later.removeAll(again);
        reached.removeAll(again);
        next.addAll(again);
      }
      final id = next.removeLast();
      if (!reached.add(id)) continue;
      BuiltFunction? body;
      final known = kept[id];
      if (known != null &&
          !changes.touched.contains(id.library) &&
          !stale.contains(id)) {
        body = known;
      } else if (_instances[id] case final instance?) {
        made.add(id);
        if (old.idle.contains(id)) {
          body = _neverEntered(id);
        } else {
          instance.waits = false;
          _refusals.remove(id);
          body = instance.body = _packed(_build(instance, false));
        }
      } else if (_deferred[id] case final call?) {
        made.add(id);
        body = call.body = _packed(_complete(call));
        if (!isLoaded && call.answers!.isNotEmpty) {
          load();
          body = call.body = _packed(_complete(call));
        }
        if (call.answers!.any((a) => !a.isOfClasses)) {
          throw NeedsWhole(_why('new', id, from, kept));
        }
      } else if (_tableBodies[id] case final table?) {
        made.add(id);
        body = table;
      } else if (changes.touched.contains(id.library) || stale.contains(id)) {
        later.add(id);
      }
      if (body == null) continue;
      bodies[id] = body;
      for (final c in body.callees) {
        from[c] ??= id;
      }
      next.addAll(body.callees);
    }
    if (later.isNotEmpty) throw NeedsWhole(_why('no source', later.first, from, kept));
    _finishConstants();
    for (final key in _worldOf()) {
      if (!old.world.contains(key)) {
        final tag = int.tryParse(key.split(' ').last);
        final name = [
          for (final MapEntry(:key, :value)
              in (_tags as _LastingTags)._named.entries)
            if (value == tag) key,
        ];
        throw NeedsWhole('world: $key $name');
      }
    }
    _tags.settle();
    if ((_tags as _LastingTags).moved) throw NeedsWhole('tags');
    final edges = Map.of(layouts);
    layouts.clear();
    edges.forEach((tag, own) => layouts[_tags[tag]] = own);
    _constants.data.updateAll(
      (_, c) => (tag: _tags[c.tag], text: c.text, fields: c.fields),
    );
    final own = [for (final id in made) ?bodies[id]];
    final settled = numbering!._add(this, own);
    for (final f in settled) {
      bodies[f.code.declaration] = f;
    }
    numbering!
      .._next = bodies
      ..translated = made.length
      ..isWhole = false;
    final facts = _joined(old.facts, _facts(own, const {}), bodies);
    stderr.writeln('PARTLY ${made.length} of ${bodies.length}');
    return MirProgram(facts, numbering!._settled, [...bodies.values]);
  }

  /// Asks for the members that generic classes and mixins in [touched] have for
  /// the objects of the program.
  void _ownMembers(Set<String> touched) {
    void ask(_Routine routine) {
      final e = routine.element;
      if (!_supports(routine)) return;
      final limits = _limitsOf(routine);
      if (limits.contains(null)) return;
      if (e.body.isNone && e is! PropertyAccessorElement) return;
      _request(routine, [for (final k in limits) k!]);
    }

    List<DartType> typesOf(ExecutableElement e, List<DartType> own) {
      final parameters = _Routine._parametersOf(e);
      final types = [...own, for (final p in e.typeParameters) p.own.type];
      return ownTypes(parameters, shapesOf(parameters, types));
    }

    for (final c in _objects.created.toList()) {
      for (final MapEntry(key: _FieldOf(:field, :nth), value: place)
          in c.fields.entries) {
        if (!touched.contains('${field.library.uri}')) continue;
        final own = c.layers
            .firstWhere(
              (l) => l.type.element == field.enclosingElement && l.nth == nth,
            )
            .type
            .typeArguments;
        if (!field.isLate) continue;
        for (final e in [field.getter, ?field.setter]) {
          ask(_Routine(e, typesOf(e, own), nth: nth, place: place));
        }
      }
      for (final (:type, :nth) in c.layers) {
        final element = type.element;
        if (element.typeParameters.isEmpty && element is! MixinElement ||
            !touched.contains('${element.library.uri}')) {
          continue;
        }
        for (final e in element.members) {
          if (e is! ExecutableElement || e is ConstructorElement) continue;
          if (e.isStatic || e.body.isNone || e.isExternal) continue;
          ask(_Routine(e, typesOf(e, type.typeArguments), nth: nth));
        }
      }
    }
  }

  /// The declaration that [id] is code of, as [_Changes] names it.
  static String _memberOf(Declaration id) {
    final end = id.name.indexOf(RegExp(r'[<\[@]'));
    final name = (end < 0 ? id.name : id.name.substring(0, end)).replaceFirst(
      RegExp(r'\b[gs]et:'),
      '',
    );
    return '${id.library} ${name.contains('.') ? '' : '.'}$name';
  }

  Map<Declaration, _Recipe> _recipes() => {
    for (final _Instance(:id, :routine) in _instances.values)
      if (routine.types.isNotEmpty &&
          routine.place == null &&
          routine.alias == null &&
          routine.inherited == null &&
          !routine.isForwarder &&
          !id.library.startsWith('dart') &&
          routine.element is! LocalFunctionElement)
        id: _Recipe(
          '${routine.library.uri}',
          routine.element.enclosingElement?.name ?? '',
          routine.element.name,
          [for (final t in routine.shape) (_TypeWriter(model)..add(t)).words],
          sort: _TypeReader.sortOf(routine.element),
          isBody: routine.isBody,
          nth: routine.nth,
        ),
  };

  String _why(
    String what,
    Declaration id,
    Map<Declaration, Declaration> from,
    Map<Declaration, BuiltFunction> kept,
  ) {
    final path = <String>[
      'recipe ${numbering!._stored!.recipes[id]?.types} of '
          '${numbering!._stored!.recipes.length}',
    ];
    for (Declaration? at = id; at != null && path.length < 3; at = from[at]) {
      path.add('${kept.containsKey(at) ? 'old' : 'NEW'} '
          '${_instances[at]?.waits} ${at.library} ${at.name}');
    }
    final head = id.name.split(RegExp(r'[<(@]')).first.replaceAll('.closure', '');
    for (final k in {..._instances.keys, ..._deferred.keys, ...kept.keys}) {
      if (k.library == id.library &&
          k.name.startsWith(head) &&
          (id.library != 'dartc:members' ||
              k.name.split('(').first == id.name.split('(').first)) {
        path.add('like ${kept.containsKey(k)} ${_instances[k]?.waits} ${k.name}');
      }
    }
    if (RegExp(r'@(\d{10,})').firstMatch(id.name) case final m?) {
      final row = int.parse(m.group(1)!) >> 32;
      for (final e in (_tags as _LastingTags)._named.entries) {
        if (e.value >> 32 == row) path.add('tag ${e.value} ${e.key}');
      }
    }
    return '$what: ${path.join('\n    from ')}';
  }

  /// The facts [a] of the last program and those of what is new, [b].
  ProgramFacts _joined(
    ProgramFacts a,
    ProgramFacts b,
    Map<Declaration, BuiltFunction> bodies,
  ) => ProgramFacts(
    start: a.start,
    eventLoop: a.eventLoop,
    libraryCleanup: a.libraryCleanup,
    entries: a.entries,
    heapless: a.heapless,
    places: {...a.places, ...b.places},
    // Only the whole program tells all that the form of a type has.
    constants: {...b.constants, ...a.constants},
    failures: {...a.failures, ...b.failures},
    layouts: {...a.layouts, ...b.layouts},
    generalTags: a.generalTags,
    labels: switch ((a.labels, b.labels)) {
      (final a?, final b?) => (base: a.base, names: {...a.names, ...b.names}),
      _ => a.labels,
    },
    features: a.features,
    scalarFunctions: {...a.scalarFunctions, ...b.scalarFunctions},
    readsTraces: a.readsTraces,
    tracesErrors: a.tracesErrors,
    startsIsolates: a.startsIsolates,
    servesHandles: a.servesHandles,
    initial: {...a.initial, ...b.initial},
    lazy: {...a.lazy, ...b.lazy},
    refusals: {
      for (final MapEntry(:key, :value) in [
        ...b.refusals.entries,
        ...a.refusals.entries,
      ])
        if (!bodies.containsKey(key)) key: value,
    },
  );

  /// A text that is the same for the same [value] in each program.
  String _keyOfConstant(Constant value) {
    String all(Iterable<Constant> values) =>
        values.map(_keyOfConstant).join(',');
    if (value.text case final text?) return '"$text"${text.length}';
    if (value.integer ?? value.boolean case final known?) return '$known';
    if (value.floating case final n?) return '${_doubleBits(n)}d';
    if (value.isNull) return 'null';
    if (value.symbol case final name?) return '#$name ${value.privacy?.uri}';
    if (value.about case final type?) return 'type ${type.key}';
    final own = '${value.type.key}:';
    if (value.elements ?? value.members case final items?) {
      return '$own[${all(items)}]';
    }
    if (value.entries case final map?) {
      return '$own{${all(map.keys)}:${all(map.values)}}';
    }
    if (value.fields case final fields?) {
      return '$own(${all(fields.positional)};${fields.named.keys}'
          '${all(fields.named.values)})';
    }
    if (_constantFunction(value) case final f?) {
      return '$own${f.declaration}${f.types.map((t) => t.key)}';
    }
    return '$own${value.enumIndex}<${all(_constantParts(value).values)}>';
  }
}
