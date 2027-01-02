part of '../dartc_frontend.dart';

/// What is different in a program that is built again.
final class _Changes(
  /// The libraries whose functions are translated again.
  final Set<String> touched,

  /// The names of members of classes whose declarations look different from
  /// outside. What chooses among classes goes by them.
  final Set<String> names,

  /// All declarations that do, each with its library and class.
  final Set<String> members,

  /// The classes whose objects are others now, each with its library.
  final Set<String> classes,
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

  /// By the library and the name of the class of each type, or nothing.
  final Map<String, List<_Question>> questions,
  final _General general,

  /// The function objects by their tags, the boxes, and the functions that show.
  final Map<int, _StoredTarget> targets,
  final List<_StoredBox> boxes,
  final List<List<String>> shows,
  final List<_StoredMade> made,
  final Map<int, int> shapes,

  /// What stands for the type parameters whose code all types share.
  final Map<String, _StoredReached> reached,
);

/// What can be a general word: instances by the types of their classes and by
/// those that they have, numbers, and whether types show as they are.
typedef _General = ({
  List<List<String>> classes,
  List<List<String>> types,
  Set<Scalar> scalars,
  Set<bool> shown,
});

extension LibraryMirStored on LibraryMir {
  static Map<String, List<Tree>> _treesOf(LibrarySources libraries) => {
    for (final l in [...libraries.own, ...libraries.standard])
      '${l.uri}': [for (final f in l.file.files) f.tree],
  };

  /// What changed since [old].
  _Changes _changesSince(_Stored old) {
    final now = _treesOf(libraries);
    final touched = <String>{}, names = <String>{}, members = <String>{};
    final classes = <String>{};
    var isSeen = old.trees.keys.any((uri) => !now.containsKey(uri));
    now.forEach((uri, trees) {
      final before = old.trees[uri];
      if (before == null || before.length != trees.length) {
        isSeen = true;
        touched.add(uri);
        return;
      }
      for (final (i, tree) in trees.indexed) {
        if (identical(tree, before[i])) continue;
        touched.add(uri);
        final a = outlineOf(before[i].source), b = outlineOf(tree.source);
        for (final key in {...a.keys, ...b.keys}) {
          if (a[key] == b[key]) continue;
          isSeen = true;
          final isNew = a[key] == null, name = key.split('.').last;
          final shown = a[key] ?? b[key]!;
          final owner = key.substring(key.indexOf(' ') + 1).split('.').first;
          if (key.endsWith('{') && !key.contains(' ')) {
            if (a[key] != null)
              classes.add('$uri ${key.substring(0, key.length - 1)}');
            continue;
          }
          if (key.startsWith('v ') &&
              owner.isNotEmpty &&
              !shown.startsWith('static ') &&
              !shown.startsWith('const ')) {
            classes.add('$uri $owner');
          }
          {
            final plain = name.replaceAll('=', '');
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
    return _Changes(touched, names, members, _newVersions(classes));
  }

  /// Takes all of [changed] and the classes below them for new ones.
  Set<String> _newVersions(Set<String> changed) {
    if (changed.isEmpty) return const {};
    String nameOf(InterfaceElement e) => '${e.library.uri} ${e.name}';
    final found = {
      for (final l in libraries.own)
        for (final e in l.declarations)
          if (e is InterfaceElement &&
              (changed.contains(nameOf(e)) ||
                  e.allSupertypes.any(
                    (t) => changed.contains(nameOf(t.element)),
                  )))
            nameOf(e),
    };
    final versions = numbering!._versions;
    for (final name in found) {
      versions[name] = '#${int.parse(versions[name]?.substring(1) ?? '0') + 1}';
    }
    return {...found, ...changed};
  }

  /// All that functions which are only made at the end follow from, as names.
  Set<String> _worldOf() => {
    for (final c in _objects.created) ...[
      'class ${c.tag}',
      if (_known.isEmpty) 'told ${c.tag}',
    ],
    for (final t in _closures.targets) 'function ${t.tag}',
    for (final tag in _closures.opened.keys) 'opened $tag',
    for (final k in _closures.shows) 'shown ${k.key}',
    for (final k in _generalKinds) 'general ${k.key}',
    for (final s in _generalScalars) 'scalar $s',
    for (final k in _runtimeTypes.keys) 'type $k',
    for (final (symbol: _, sort: _, key: _, :type) in _forms)
      if (type is InterfaceType)
        'form ${type.element.library.uri} ${type.element.name}',
    for (final k in _boxes.keys) 'box $k',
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
      ..._flags,
      ('redirectsPrint', _redirectsPrint),
      ('general', _general != null),
      ('imports', _imports.isNotEmpty),
      ('schedules', _usesEvents),
      ('interrupts', _usesInterrupts),
    ])
      if (isSo) name,
  };

  /// Takes what was so in the last program for what is.
  void _know(_Stored old) {
    _known = old.world;
    bool has(String name) => _known.contains(name);
    readsTraces |= has('readsTraces');
    servesHandles |= has('servesHandles');
    receivesFromC |= has('receivesFromC');
    startsIsolates |= has('startsIsolates');
    endsIsolates |= has('endsIsolates');
    _readsNames |= has('readsNames');
    _testsTypes |= has('testsTypes');
    _makesTypes |= has('makesTypes');
    _namesGenericFunctions |= has('namesGeneric');
    _namesFutureOr |= has('namesFutureOr');
    _asksRecords |= has('asksRecords');
    _redirectsPrint |= has('redirectsPrint');
    _constants.old = old.made;
    _oldShapes = old.shapes;
    _generalScalars.addAll(old.general.scalars);
    _typesShown.addAll(old.general.shown);
  }

  _General _generalOf() {
    List<String> words(DartType type) => (_TypeWriter(model)..add(type)).words;
    return (
      classes: [
        ...?_unread?.general.classes,
        for (final c in _generalInstances.classes) words(c.shape),
      ],
      types: [
        ...?_unread?.general.types,
        for (final t in _generalInstances.types) words(t),
      ],
      scalars: {..._generalScalars},
      shown: {..._typesShown},
    );
  }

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
    final loaded = <_Class>{};
    var general = const <_Class>{};
    final recall = _recall = _Recall(this, old, reader, changes);
    _know(old);
    void load() {
      if (isLoaded) return;
      isLoaded = true;
      for (final words in old.classes) {
        if (reader.find(words, except: changes.classes) case final type?) {
          final c = _objects.at(type as InterfaceType);
          loaded.add(c);
          _objects.create(c);
        }
      }
      List<DartType> found(List<List<String>> all) => [
        for (final words in all) ?reader.find(words, except: changes.classes),
      ];
      final classes = {
        for (final t in found(old.general.classes))
          _objects.at(t as InterfaceType),
      }.toList()..sort((a, b) => a.tag.compareTo(b.tag));
      final was = _Instances(
        classes,
        types: [for (final t in found(old.general.types)) t as InterfaceType],
      );
      _generalInstances = _generalInstances.union(was);
      // New code can have made more of them by now.
      general = {...classes, ..._objects.all(was).where(loaded.contains)};
      recall.others();
    }

    // The classes that the last program has are known to those that stay.
    final seen = <_Class>{};
    final declared = <String>{...changes.touched};
    late final callers = () {
      final result = <Declaration, List<Declaration>>{};
      kept.forEach((id, body) {
        for (final c in body.callees) {
          (result[c] ??= []).add(id);
        }
      });
      return result;
    }();

    bool isLate(Declaration id) =>
        id.library.startsWith('dartc:') && !id.library.startsWith('dartc:_');

    /// Has [ids] be made again, and for each that only code tells how to make
    /// one function that has such code. Gives those that are in the program.
    List<Declaration> renew(Iterable<Declaration> ids) {
      final next = [...ids], result = <Declaration>[];
      while (next.isNotEmpty) {
        final id = next.removeLast();
        if (!kept.containsKey(id) || !stale.add(id)) continue;
        if (changes.touched.contains(id.library)) continue;
        if (reached.remove(id)) result.add(id);
        if (isLate(id)) {
          final all = callers[id] ?? const <Declaration>[];
          if (all.any((c) => stale.contains(c) && !isLate(c))) continue;
          next.addAll([
            ?all.where((c) => !isLate(c)).firstOrNull ?? all.firstOrNull,
          ]);
        } else if (declared.add(id.library)) {
          _allOf(id.library);
        }
      }
      return result;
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
            (id) =>
                _instances.containsKey(id) ||
                _deferred.containsKey(id) ||
                _tableBodies.containsKey(id),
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
          final outdated = [
            for (final id in made)
              if (_deferred[id] case final call?
                  when reached.contains(id) &&
                      call.body != null &&
                      !call.isCurrent)
                id,
          ];
          if (outdated.isNotEmpty) {
            reached.removeAll(outdated);
            next.addAll(outdated);
            continue;
          }
          final fresh = _objects.created.difference(seen);
          seen.addAll(fresh);
          final changed = renew([
            for (final c in fresh)
              if (!loaded.contains(c)) ..._changedBy(c, old, reader, changes),
            if (_objects.all(_generalInstances) case final all
                when !general.containsAll(all)) ...[
              if ((general = {...all}).isNotEmpty)
                for (final q in old.questions['general'] ?? const <_Question>[])
                  ...q.functions,
            ],
            ...recall.changed(),
          ]);
          // What they call is gone.
          final others = changed.isEmpty
              ? renew([for (final id in later) ...?callers[id]])
              : changed;
          if (changed.isEmpty && others.isNotEmpty) {
            reached.removeAll(later);
            later.clear();
          }
          if (others.isNotEmpty) {
            next.addAll(others);
            continue;
          }
          if (later.isNotEmpty) {
            // Code that is gone by now can have asked for it.
            final called = <Declaration>{}, open = [root];
            while (open.isNotEmpty) {
              final id = open.removeLast();
              if (called.add(id)) open.addAll([...?bodies[id]?.callees]);
            }
            later.retainAll(called);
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
    if (later.isNotEmpty)
      throw NeedsWhole(_why('no source', later.first, from, kept));
    _finishConstants();
    final hasTypes = _runtimeTypes.keys.any((k) => !_known.contains('type $k'));
    if (hasTypes) {
      load();
      _checkForms(reader);
      _describeForms();
      if (bodies.containsKey(_typeTextGeneral)) _showTypes();
    }
    final events = '${_events?.uri}';
    if (!_usesInterrupts && bodies.containsKey(interruptIsolate) ||
        !_usesEvents && bodies.keys.any((id) => id.library == events)) {
      throw NeedsWhole('events');
    }
    for (final key in _worldOf()) {
      if (!_grows.contains(key.split(' ').first) && !old.world.contains(key)) {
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
    if (hasTypes) _coverTypes();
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

  /// The deferred functions of [old] that change with objects of [c].
  Iterable<Declaration> _changedBy(
    _Class c,
    _Stored old,
    _TypeReader reader,
    _Changes changes,
  ) sync* {
    final shape = c.shape;
    for (final e in {
      c.element,
      for (final t in c.type.allSupertypes) t.element,
    }) {
      for (final q
          in old.questions['${e.library.uri} ${e.name}'] ??
              const <_Question>[]) {
        final type = reader.find(q.type!, except: changes.classes);
        if (type is! InterfaceType) continue;
        if (q.about == .ownClasses
            ? hasOwnShape(shape, type)
            : hasShape(shape, type)) {
          yield* q.functions;
        }
      }
    }
    // Their ranges go over the tags of classes that had no objects.
    if (!(_tags as _LastingTags).isKnown(c.tag)) return;
    for (final q in old.questions[''] ?? const <_Question>[]) {
      yield* q.functions;
    }
  }

  /// What a program can have more of, by the first words that [_worldOf] has.
  static const _grows = {
    'class',
    'general',
    'function',
    'opened',
    'shown',
    'box',
    'type',
    'form',
    'made',
    'namesGeneric',
    'namesFutureOr',
    'asksRecords',
  };

  /// Describes those again that the last program had and that now have one more
  /// type.
  void _checkForms(_TypeReader reader) {
    final fresh = {
      for (final (symbol: _, sort: _, key: _, :type) in _forms)
        if (type is InterfaceType &&
            !_known.contains(
              'form ${type.element.library.uri} ${type.element.name}',
            ))
          type.element,
    };
    if (fresh.isEmpty) return;
    for (final key in _known) {
      if (!key.startsWith('form ')) continue;
      final [_, uri, name] = key.split(' ');
      for (final t
          in reader._find(uri, name)?.allSupertypes ??
              const <InterfaceType>[]) {
        // That one tells it from now on.
        if (fresh.contains(t.element)) {
          _shapedType(reader._find(uri, name)!.thisType, const []);
          break;
        }
      }
    }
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
          !id.library.startsWith('dart') &&
          routine.element is! LocalFunctionElement &&
          routine.inherited == null &&
          routine.alias == null)
        id: ?_Recipe.of(routine),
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
      path.add(
        '${kept.containsKey(at) ? 'old' : 'NEW'} '
        '${_instances[at]?.waits} ${at.library} ${at.name}',
      );
    }
    final head = id.name
        .split(RegExp(r'[<(@]'))
        .first
        .replaceAll('.closure', '');
    for (final k in {..._instances.keys, ..._deferred.keys, ...kept.keys}) {
      if (k.library == id.library &&
          k.name.startsWith(head) &&
          (id.library != 'dartc:members' ||
              k.name.split('(').first == id.name.split('(').first)) {
        path.add(
          'like ${kept.containsKey(k)} ${_instances[k]?.waits} ${k.name}',
        );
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
    // Only the whole program tells all objects that a type has.
    constants: {
      ...b.constants,
      ...a.constants,
      for (final f in _forms) f.symbol: ?b.constants[f.symbol],
    },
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
