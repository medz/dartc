part of '../dartc_frontend.dart';

extension on LibraryMir {
  /// What [entry] reaches, with what of it [old] has.
  MirProgram _after(_Stored old) {
    try {
      final part = _Partial(this, old, _changesSince(old));
      final result = part.build(start!);
      numbering!._nextStored = _store(part.reached, old, part.changes.touched)
        ..facts = result.facts;
      return result;
    } on NeedsWhole {
      numbering!
        ..reset()
        .._goesOn = false;
      rethrow;
    }
  }

  _Deferred _startOf(_Routine main) => _Deferred(
    start!,
    main,
    _Demand(const []),
    [if (entry!.formalParameters.any((p) => p.isPositional)) _Value.arguments],
    _Value.nullValue,
    (f, given) => f._callMain(given),
  );
}

/// A program that only translates what follows from [changes], and takes all
/// other functions from the last one, [old]. Throws [NeedsWhole] if that is not
/// possible.
final class _Partial(
  final LibraryMir sources,
  final _Stored old,
  final _Changes changes,
) {
  this {
    sources
      .._recall = recall
      .._know(old);
  }

  late final reader = _TypeReader(sources);
  late final recall = _Recall(sources, old, reader, changes);
  late final Map<Declaration, BuiltFunction> kept =
      sources.numbering!._functions;

  /// The functions of the last program that are made again all the same.
  final stale = <Declaration>{};

  final bodies = <Declaration, BuiltFunction>{};
  final reached = <Declaration>{}, made = <Declaration>{};
  final next = <Declaration>[];

  /// What only a function that comes later declares.
  final later = <Declaration>{};

  /// The libraries whose declarations are all asked for.
  late final declared = <String>{...changes.touched};

  /// The functions that call each one of the last program.
  late final callers = () {
    final result = <Declaration, List<Declaration>>{};
    kept.forEach((id, body) {
      for (final c in body.callees) {
        (result[c] ??= []).add(id);
      }
    });
    return result;
  }();

  /// The classes of the last program, and what can be a general word, once
  /// [load] has read them.
  final loaded = <_Class>{};
  var general = const <_Class>{};
  bool isLoaded = false;

  /// The classes whose objects have been looked at.
  final seen = <_Class>{};
  final asked = <_Target>{};
  bool hasMembers = false;

  bool isTouched(Declaration id) => changes.touched.contains(id.library);

  /// Whether only the end tells what is in the function [id].
  static bool isLate(Declaration id) =>
      id.library.startsWith('dartc:') && !id.library.startsWith('dartc:_');

  MirProgram build(Declaration root) {
    findStale();
    changes.touched.forEach(sources._askAll);
    if (changes.touched.contains('${sources.entry!.library.uri}')) askEntry();
    next.add(root);
    while (next.isNotEmpty || goOn(root)) {
      visit(next.removeLast());
    }
    if (later.isNotEmpty) {
      throw NeedsWhole('no source of ${later.first}');
    }
    return finish();
  }

  /// Finds the functions that choose among members which look different now, or
  /// that call one.
  void findStale() {
    final _Changes(:names, :members) = changes;
    if (names.isEmpty && members.isEmpty) return;
    final words = RegExp(
      '(?:method|call|etter) (?:${names.map(RegExp.escape).join('|')})\\[',
    );
    for (final MapEntry(key: id, :value) in kept.entries) {
      // Those of the libraries begin in the same way.
      if (!isLate(id)) continue;
      if (names.isNotEmpty && words.hasMatch(id.name) ||
          value.callees.any(
            (c) => isTouched(c) && members.contains(_memberOf(c)),
          )) {
        stale.add(id);
      }
    }
  }

  void askEntry() {
    final entry = sources.entry!, main = _Routine(entry, const []);
    if (_commandSignature(entry)) {
      sources._request(main, sources._entryKinds(entry)!);
    } else {
      // Only for the call that it has.
      sources._complete(sources._startOf(main));
    }
  }

  void visit(Declaration id) {
    if (!reached.add(id)) return;
    final body = bodyOf(id);
    if (body == null) return;
    bodies[id] = body;
    next.addAll(body.callees);
  }

  BuiltFunction? bodyOf(Declaration id) {
    final isOld = !isTouched(id) && !stale.contains(id);
    if (kept[id] case final known? when isOld) return known;
    if (sources._instances[id] case final instance?) {
      made.add(id);
      return old.idle.contains(id)
          ? sources._neverEntered(id)
          : translate(instance);
    }
    if (sources._deferred[id] case final call?) {
      made.add(id);
      final body = call.body = sources._packed(sources._complete(call));
      if (isLoaded || call.answers!.isEmpty) return body;
      load();
      return call.body = sources._packed(sources._complete(call));
    }
    if (sources._tableBodies[id] case final table?) {
      made.add(id);
      return table;
    }
    if (!isOld) later.add(id);
    return null;
  }

  BuiltFunction? translate(_Instance instance) {
    instance.waits = false;
    sources._refusals.remove(instance.id);
    return instance.body = sources._packed(sources._build(instance, false));
  }

  /// Reads the classes that the last program had.
  void load() {
    if (isLoaded) return;
    isLoaded = true;
    List<InterfaceType> found(List<List<String>> all) => [
      for (final words in all)
        if (reader.find(words, except: changes.classes) case final type?)
          type as InterfaceType,
    ];
    final objects = sources._objects;
    for (final type in found(old.classes)) {
      final c = objects.at(type);
      loaded.add(c);
      objects.create(c);
    }
    final classes = {
      for (final t in found(old.general.classes)) objects.at(t),
    }.toList()..sort((a, b) => a.tag.compareTo(b.tag));
    final was = _Instances(classes, types: found(old.general.types));
    sources._generalInstances = sources._generalInstances.union(was);
    // New code can have made more of them by now.
    general = {...classes, ...objects.all(was).where(loaded.contains)};
    recall.others();
  }

  /// Has [ids] be made again, and for each that only code tells how to make
  /// one function that has such code. Gives those that are in the program.
  List<Declaration> renew(Iterable<Declaration> ids) {
    final next = [...ids], result = <Declaration>[];
    while (next.isNotEmpty) {
      final id = next.removeLast();
      if (!kept.containsKey(id) || !stale.add(id) || isTouched(id)) continue;
      if (reached.remove(id)) result.add(id);
      if (isLate(id)) {
        final all = callers[id] ?? const <Declaration>[];
        if (all.any((c) => stale.contains(c) && !isLate(c))) continue;
        next.addAll([
          ?all.where((c) => !isLate(c)).firstOrNull ?? all.firstOrNull,
        ]);
      } else if (declared.add(id.library)) {
        sources._askAll(id.library);
      }
    }
    return result;
  }

  /// Finds more to visit, now that all before has been. False if nothing is
  /// left.
  bool goOn(Declaration root) {
    while (true) {
      final again = takeAsked();
      if (again.isNotEmpty) {
        later.removeAll(again);
        reached.removeAll(again);
        next.addAll(again);
        return true;
      }
      if (askClosures() || askGeneric() || askAround()) continue;
      if (!hasMembers) {
        hasMembers = true;
        load();
        sources._ownMembers(changes.touched);
        continue;
      }
      final more = findOutdated() ?? findChanged();
      if (more.isEmpty) {
        forgetUncalled(root);
        return false;
      }
      next.addAll(more);
      return true;
    }
  }

  /// The functions that calls widened, and those of [later] that have a source
  /// by now.
  List<Declaration> takeAsked() {
    final LibraryMir(:_waiting, :_instances, :_deferred, :_tableBodies) =
        sources;
    final again = [
      for (final i in _waiting)
        if (made.contains(i.id) && !old.idle.contains(i.id)) i.id,
      for (final id in later)
        if (_instances.containsKey(id) ||
            _deferred.containsKey(id) ||
            _tableBodies.containsKey(id))
          id,
    ];
    _waiting.clear();
    return again;
  }

  /// Asks for the closures in what is touched. One that only functions of the
  /// last program call comes from its object.
  bool askClosures() {
    var isMore = false;
    for (final t in sources._closures.targets.toList()) {
      final routine = t.routine;
      if (routine.element is! LocalFunctionElement ||
          !changes.touched.contains('${routine.library.uri}') ||
          !asked.add(t)) {
        continue;
      }
      final limits = sources._limitsOf(routine).skip(1);
      if (limits.contains(null)) continue;
      sources._request(routine, [
        _Functions([t]),
        for (final k in limits) k!,
      ]);
      isMore = true;
    }
    return isMore;
  }

  /// Asks for the instances of generic functions as the last program had them.
  bool askGeneric() {
    var isMore = false;
    for (final id in later) {
      final recipe = old.recipes[id];
      if (recipe == null || !made.add(id)) continue;
      final routine = reader.routine(recipe);
      if (routine == null) continue;
      final limits = sources._limitsOf(routine);
      if (limits.contains(null)) continue;
      sources._request(routine, [for (final k in limits) k!]);
      isMore = true;
    }
    return isMore;
  }

  /// Translates what declares a closure of [later], which can be out of the
  /// program by now.
  bool askAround() {
    var isMore = false;
    for (final id in later) {
      final parts = id.name.split('.closure@');
      for (var n = 1; n < parts.length; n++) {
        final around = parts.take(n).join('.closure@');
        for (final i in sources._instances.values.toList()) {
          if (i.body == null &&
              i.id.library == id.library &&
              i.id.name.startsWith(around)) {
            translate(i);
            isMore = true;
          }
        }
      }
    }
    return isMore;
  }

  /// The new functions whose answers are others by now, or null without any.
  List<Declaration>? findOutdated() {
    final found = [
      for (final id in made)
        if (sources._deferred[id] case final call?
            when reached.contains(id) && call.body != null && !call.isCurrent)
          id,
    ];
    reached.removeAll(found);
    return found.isEmpty ? null : found;
  }

  /// The functions of the last program that change with what is new.
  List<Declaration> findChanged() {
    final fresh = sources._objects.created.difference(seen);
    seen.addAll(fresh);
    final all = sources._objects.all(sources._generalInstances).toSet();
    final isMore = !general.containsAll(all);
    if (isMore) general = all;
    final changed = renew([
      for (final c in fresh)
        if (!loaded.contains(c)) ...changedBy(c),
      if (isMore)
        for (final q
            in old.questions[_About.general.name] ?? const <_Question>[])
          ...q.functions,
      ...recall.changed(),
    ]);
    if (changed.isNotEmpty) return changed;
    // What they call is gone.
    final others = renew([for (final id in later) ...?callers[id]]);
    if (others.isNotEmpty) {
      reached.removeAll(later);
      later.clear();
    }
    return others;
  }

  /// The deferred functions of the last program that change with objects of [c].
  Iterable<Declaration> changedBy(_Class c) sync* {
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
    if (!(sources._tags as _LastingTags).isKnown(c.tag)) return;
    for (final q in old.questions[''] ?? const <_Question>[]) {
      yield* q.functions;
    }
  }

  /// Takes out of [later] what only code that is gone by now asked for.
  void forgetUncalled(Declaration root) {
    if (later.isEmpty) return;
    final called = <Declaration>{}, open = [root];
    while (open.isNotEmpty) {
      final id = open.removeLast();
      if (called.add(id)) open.addAll([...?bodies[id]?.callees]);
    }
    later.retainAll(called);
  }

  MirProgram finish() {
    sources._finishConstants();
    final hasTypes = sources._runtimeTypes.keys.any(
      (k) => !sources._known.contains('type $k'),
    );
    if (hasTypes) {
      load();
      checkForms();
      sources._describeForms();
      if (bodies.containsKey(_typeTextGeneral)) sources._showTypes();
    }
    checkWorld();
    sources._tags.settle();
    if ((sources._tags as _LastingTags).moved) throw NeedsWhole('tags');
    if (hasTypes) sources._coverTypes();
    sources._numberTags();
    final numbering = sources.numbering!;
    final own = [for (final id in made) ?bodies[id]];
    for (final f in numbering._add(sources, own)) {
      bodies[f.code.declaration] = f;
    }
    numbering
      .._next = bodies
      ..translated = made.length
      ..isWhole = false;
    return MirProgram(
      sources._joined(old.facts, sources._facts(own, const {}), bodies),
      numbering._settled,
      [...bodies.values],
    );
  }

  /// What a program can have more of, by the first words that `_worldOf` has.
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

  void checkWorld() {
    final events = '${sources._events?.uri}';
    if (!sources._usesInterrupts && bodies.containsKey(interruptIsolate) ||
        !sources._usesEvents && bodies.keys.any((id) => id.library == events)) {
      throw NeedsWhole('events');
    }
    for (final key in sources._worldOf()) {
      if (!_grows.contains(key.split(' ').first) && !old.world.contains(key)) {
        throw NeedsWhole(key);
      }
    }
  }

  /// Describes those again that the last program had and that now have one more
  /// type.
  void checkForms() {
    final fresh = {
      for (final (symbol: _, sort: _, key: _, :type) in sources._forms)
        if (type is InterfaceType &&
            !sources._known.contains(
              'form ${type.element.library.uri} ${type.element.name}',
            ))
          type.element,
    };
    if (fresh.isEmpty) return;
    for (final key in sources._known) {
      if (!key.startsWith('form ')) continue;
      final [_, uri, name] = key.split(' ');
      final element = reader._find(uri, name);
      // That one tells it from now on.
      if (element != null &&
          element.allSupertypes.any((t) => fresh.contains(t.element))) {
        sources._shapedType(element.thisType, const []);
      }
    }
  }

  /// What a name has before its type arguments and its place.
  static final _member = RegExp(
    r'^(?:[\w$]+\.)?(?:[gs]et:)?(?:unary-|<<|[\w$]+|\W+?)(?=[<\[@]|$)',
  );

  /// The declaration that [id] is code of, as the changes name it.
  static String _memberOf(Declaration id) {
    final name = (_member.stringMatch(id.name) ?? id.name).replaceFirst(
      RegExp(r'\b[gs]et:'),
      '',
    );
    return '${id.library} ${name.contains('.') ? '' : '.'}$name';
  }
}
