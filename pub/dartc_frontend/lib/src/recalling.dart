part of '../dartc_frontend.dart';

/// What an answer follows from.
enum _About() {
  /// The classes of objects that fit a type, or with none all of them.
  classes,

  /// Those that run the code that a class has for a type.
  ownClasses,

  /// What can be a general word.
  general,

  /// The opened functions that fit a type.
  functions,

  /// Those that compare what they hold.
  equalFunctions,

  /// The tags of all of them.
  functionTags,

  /// The functions that the text of any object names.
  shown,

  /// The boxes, or those of one shape.
  boxes,

  /// The constants that are made when they are first read.
  constants,

  /// What messages do with the objects of each class.
  shapes,

  /// Whether some code does what the name tells.
  flag,

  /// What [LibraryMirStored._know] takes from the last program.
  known,
}

/// A constant that is made when it is first read, and its type.
typedef _StoredMade = (Declaration id, List<String> type);

/// The types that stood for a type parameter, and the functions that change with
/// more of them.
typedef _StoredReached = ({
  List<List<String>> types,
  List<Declaration> readers,
});

/// Deferred functions that change with what [about] tells. For classes and
/// functions these have to fit [type], if there is one.
final class _Question(final _About about, [final List<String>? type]) {
  final functions = <Declaration>[];
}

/// What the last program had, as far as what is new has asked for it.
final class _Recall(
  final LibraryMir sources,
  final _Stored old,
  final _TypeReader reader,
  final _Changes changes,
) {
  /// The functions by their types, and each type once it is read.
  late final _byType = () {
    final found = <String, List<int>>{};
    old.targets.forEach((tag, t) {
      if (t.isOpened) (found[t.type?.join('\n') ?? ''] ??= []).add(tag);
    });
    return found;
  }();
  final _types = <String, DartType?>{};
  final _asked = <DartType>{};
  final _read = <int, _Target?>{};

  /// What each box had at the last look.
  final _boxes = <String, (String made, String values)>{};
  final _seen = <int>{};

  bool _isGone(List<String>? words) =>
      words != null && !reader.declares(words, except: changes.classes);

  /// Opens the functions that had a type which fits [type].
  void functions(DartType type) {
    if (!_asked.add(type)) return;
    final fits = instancesOf(type);
    for (final key in _byType.keys.toList()) {
      if (key.isNotEmpty) {
        final own = _types[key] ??= reader.find(
          key.split('\n'),
          except: changes.classes,
        );
        if (own == null || !fits(own)) continue;
      }
      _byType.remove(key)!.forEach(target);
    }
  }

  /// Opens the functions that compare what they hold.
  void equalFunctions() {
    old.targets.forEach((tag, t) {
      if (t.isOpened && t.comparesFields) target(tag);
    });
  }

  /// The function object with [tag], or null if it is gone.
  _Target? target(int tag) => _read.containsKey(tag)
      ? _read[tag]
      : _read[tag] = switch (old.targets[tag]) {
          final stored? => _targetOf(tag, stored),
          null => null,
        };

  _Target? _targetOf(int tag, _StoredTarget stored) {
    final _StoredTarget(:type, :recipe, :bound) = stored;
    if (recipe == null) throw NeedsWhole('a function without a recipe');
    if (_isGone(type) || _isGone(bound) || recipe.types.any(_isGone)) {
      return null;
    }
    final routine = reader.routine(recipe);
    final canBeGone = changes.touched.contains(recipe.library);
    if (routine == null) {
      if (canBeGone) return null;
      throw NeedsWhole('no function ${recipe.owner}.${recipe.name}');
    }
    final closures = sources._closures;
    final found = closures.target(
      routine,
      bound == null ? null : reader.readKind(bound),
    );
    if (found.tag != tag) {
      // Another function has its place in the source.
      if (canBeGone) return null;
      final names = {
        for (final e in (sources._tags as _LastingTags)._named.entries)
          e.value: e.key,
      };
      throw NeedsWhole(
        'another function for ${recipe.name}: ${names[tag]} now ${names[found.tag]}',
      );
    }
    if (stored.isOpened) closures.open(found);
    return found;
  }

  /// What stood for the type parameter with this [name].
  _Reached reached(String name) {
    final found = _Reached();
    for (final words in old.reached[name]?.types ?? const <List<String>>[]) {
      if (reader.find(words, except: changes.classes) case final type?) {
        found.types.add(type);
      }
    }
    _counts[name] = (found, found.types.length);
    return found;
  }

  final _counts = <String, (_Reached, int)>{};

  /// Whether the next program can still find [stored], the function object with
  /// [tag], where the last one did.
  bool lasts(int tag, _StoredTarget stored) {
    final _StoredTarget(:type, :recipe, :bound) = stored;
    if (_isGone(type) || _isGone(bound)) return false;
    if (recipe == null) return true;
    if (recipe.types.any(_isGone)) return false;
    if (!changes.touched.contains(recipe.library)) return true;
    // Only the function around a closure makes it, which is translated again.
    if (recipe.local >= 0) return false;
    final routine = reader.routine(recipe);
    if (routine == null || type == null) return routine != null;
    final now = sources._closures._typeOf(routine.canonical);
    final words = (_TypeWriter(sources.model)..add(now)).words;
    return words.join(' ') == type.join(' ');
  }

  /// Whether [others] has been called.
  bool hasOthers = false;

  /// Makes the boxes and the kinds that the last program had.
  void others() {
    hasOthers = true;
    for (final (:kind, :made, shape: _, :values) in old.boxes) {
      final box = sources._boxOf(reader.readKind(kind) as _Record);
      final was = _isGone(made) ? box.kind : reader.readKind(made) as _Record;
      _boxes[box.kind.key] = (was.key, '$values');
      box.merge(was, values);
    }
    for (final words in old.shows) {
      if (!_isGone(words)) {
        sources._closures.shows.add(reader.readKind(words) as _Functions);
      }
    }
  }

  /// The functions that change with what is new since the last call.
  List<Declaration> changed() {
    final result = <Declaration>[];
    void take(String key) {
      for (final q in old.questions[key] ?? const <_Question>[]) {
        result.addAll(q.functions);
      }
    }

    for (final t in sources._closures.opened.values.toList()) {
      if (!_seen.add(t.tag) || sources._known.contains('opened ${t.tag}')) {
        continue;
      }
      for (final q
          in old.questions[_About.functions.name] ?? const <_Question>[]) {
        final words = q.type!;
        final type = _types[words.join('\n')] ??= reader.find(
          words,
          except: changes.classes,
        );
        if (type != null && instancesOf(type)(t.type)) {
          result.addAll(q.functions);
        }
      }
      take(_About.functionTags.name);
      if (t.comparesFields) take(_About.equalFunctions.name);
    }
    for (final box in sources._boxes.values) {
      final made = box.made;
      if (made == null) continue;
      final key = box.kind.key, now = (made.key, '${box._values}');
      final before = _boxes[key];
      if (before == now) continue;
      _boxes[key] = now;
      if (before == null) take(_About.boxes.name);
      take('${_About.boxes.name} ${box.kind.shape}');
    }
    for (final kind in sources._closures.shows) {
      if (_shown.add(kind.key) &&
          !sources._known.contains('shown ${kind.key}')) {
        take(_About.shown.name);
      }
    }
    final made = sources._constants.made.values.toSet();
    if (!_made.containsAll(made)) {
      _made = _made.union(made);
      take(_About.constants.name);
    }
    for (final MapEntry(key: name, value: (now, count))
        in _counts.entries.toList()) {
      if (now.types.length == count) continue;
      _counts[name] = (now, now.types.length);
      result.addAll(old.reached[name]?.readers ?? const []);
    }
    for (final (name, isSo) in sources._flags) {
      if (isSo && !sources._known.contains(name) && _flagged.add(name)) {
        take('${_About.flag.name} $name');
      }
    }
    final shapes = sources._shapes.length;
    if (shapes != _shapeCount) {
      _shapeCount = shapes;
      take(_About.shapes.name);
    }
    return result;
  }

  final _shown = <String>{}, _flagged = <String>{};
  late Set<Declaration> _made = {for (final (id, _) in old.made) id};
  late int _shapeCount = old.shapes.length;
}

extension on LibraryMir {
  /// The function object with [tag] of this program or of the last one.
  _Target? _storedTarget(int tag) => _recall?.target(tag);

  /// The function objects of this program and of the [old] one.
  Map<int, _StoredTarget> _targetsStored([
    Map<int, _StoredTarget> old = const {},
  ]) {
    List<String>? words(DartType type) {
      final result = (_TypeWriter(model)..add(type)).words;
      return result.any((w) => w.startsWith('unknown')) ? null : result;
    }

    return {
      for (final MapEntry(key: tag, value: t) in old.entries)
        if (_recall!.lasts(tag, t)) tag: t,
      for (final t in _closures.targets)
        t.tag: _StoredTarget(
          words(t.type),
          _Recipe.of(t.routine),
          t.bound == null
              ? null
              : (_TypeWriter(model)..addKind(t.bound!)).words,
          isOpened:
              _closures.opened.containsKey(t.tag) ||
              (old[t.tag]?.isOpened ?? false),
          comparesFields: t.comparesFields,
        ),
    };
  }

  /// What the last program had, if nothing has asked for it.
  _Stored? get _unread => switch (_recall) {
    _Recall(hasOthers: false, :final old) => old,
    _ => null,
  };

  List<_StoredBox> _boxesStored() => [
    ...?_unread?.boxes,
    for (final box in _boxes.values)
      if (box.made case final made?)
        (
          kind: (_TypeWriter(model)..addKind(box.kind)).words,
          made: (_TypeWriter(model)..addKind(made)).words,
          shape: box.kind.shape,
          values: box._values,
        ),
  ];

  List<_StoredMade> _madeStored() => [
    for (final (id, type) in _constants.old)
      if (!_constants.made.containsValue(id)) (id, type),
    for (final MapEntry(key: value, value: id) in _constants.made.entries)
      (id, (_TypeWriter(model)..add(_constantType(value))).words),
  ];

  Map<String, _StoredReached> _reachedStored([
    Map<String, _StoredReached> old = const {},
  ]) => {
    ...old,
    for (final MapEntry(key: v, :value) in _reached.entries)
      if (_nameOf(v) case final name)
        name: (
          types: [
            for (final t in value.types) (_TypeWriter(model)..add(t)).words,
          ],
          readers: {
            ...?old[name]?.readers,
            for (final r in value.readers)
              switch (r) {
                _Instance(:final id) || _Deferred(:final id) => id,
                _ => throw StateError('$r'),
              },
          }.toList(),
        ),
  };

  List<List<String>> _showsStored() => [
    ...?_unread?.shows,
    for (final kind in _closures.shows)
      (_TypeWriter(model)..addKind(kind)).words,
  ];

  /// Where the functions that ask for [about], and [of] those, are kept.
  String _placeOf(_About about, Object? of) => switch ((about, of)) {
    (.classes || .ownClasses, InterfaceType(:final element)) =>
      '${element.library.uri} ${element.name}',
    (.classes || .ownClasses, _) => '',
    (.boxes || .flag, final String of) => '${about.name} $of',
    _ => about.name,
  };

  /// What deferred functions among [reached] ask.
  Map<String, List<_Question>> _questions(Set<Declaration> reached) {
    final found = <(_About, Object?), _Question>{};
    final result = <String, List<_Question>>{};
    for (final id in reached) {
      final answers = _deferred[id]?.answers ?? const [];
      for (final key in {for (final a in answers) (a.about, a.of)}) {
        final (about, of) = key;
        if (about == .known) continue;
        (found[key] ??= () {
          final made = _Question(
            about,
            of is DartType ? (_TypeWriter(model)..add(of)).words : null,
          );
          (result[_placeOf(about, of)] ??= []).add(made);
          return made;
        }()).functions.add(id);
      }
    }
    return result;
  }

  /// The questions of [old] and those of what is new.
  Map<String, List<_Question>> _joinedQuestions(_Stored old) {
    // Others are asked for, but have the code that they had.
    final own = {
      for (final MapEntry(:key, :value) in _deferred.entries)
        if (value.answers != null) key,
    };
    final result = _questions(own);
    old.questions.forEach((name, all) {
      for (final q in all) {
        final left = [
          for (final id in q.functions)
            if (!own.contains(id)) id,
        ];
        if (left.isEmpty) continue;
        (result[name] ??= []).add(
          _Question(q.about, q.type)..functions.addAll(left),
        );
      }
    });
    return result;
  }
}
