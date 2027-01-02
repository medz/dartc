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

/// Tells that only the whole program answers what a function asks, and [why].
final class NeedsWhole(final String why) implements Exception;

extension on LibraryMir {
  Map<String, List<Tree>> get _trees => {
    for (final l in [...libraries.own, ...libraries.standard])
      '${l.uri}': [for (final f in l.file.files) f.tree],
  };

  /// Whether [now] has the source that [before] had, which can have been another
  /// in between.
  static bool _isSame(Tree now, Tree before) =>
      identical(now, before) ||
      now.source.length == before.source.length &&
          sameValues(now.source, before.source);

  /// What changed since [old].
  _Changes _changesSince(_Stored old) {
    final now = _trees;
    final touched = <String>{}, names = <String>{}, members = <String>{};
    final classes = <String>{};
    var isSeen = old.trees.keys.any((uri) => !now.containsKey(uri));
    now.forEach((uri, trees) {
      final before = old.trees[uri];
      if (before != null && before.length != trees.length) {
        throw NeedsWhole('the parts of $uri');
      }
      isSeen |= before == null;
      for (final (i, tree) in trees.indexed) {
        if (before != null && _isSame(tree, before[i])) continue;
        touched.add(uri);
        final a = before == null
            ? const <String, String>{}
            : outlineOf(before[i].source);
        final b = outlineOf(tree.source);
        // The order of the fields of a class decides where they are.
        isSeen |= a.keys.join('\n') != b.keys.join('\n');
        for (final key in {...a.keys, ...b.keys}) {
          if (a[key] == b[key]) continue;
          isSeen = true;
          _noteOutline(uri, key, a[key], b[key], names, members, classes);
        }
      }
    });
    var others = const <String>{};
    if (isSeen) {
      final layouts = _layouts;
      for (final MapEntry(:key, :value) in old.layouts.entries) {
        if (layouts[key] != value) throw NeedsWhole('the layout of $key');
      }
      _addUsers(touched);
      _noteLooks(old.looks, touched, names, members, classes);
      others = _newVersions(classes);
      // A type that names one of them is another by now.
      if (others.isNotEmpty) _noteLooks(old.looks, touched, names, members, {});
    }
    return _Changes(touched, names, members, others);
  }

  /// Takes note of what [key] in the library [uri] says: [was] before, [now]
  /// this time, and null where it is not there.
  void _noteOutline(
    String uri,
    String key,
    String? was,
    String? now,
    Set<String> names,
    Set<String> members,
    Set<String> classes,
  ) {
    if (key.endsWith('{') && !key.contains(' ')) {
      // A program before the last one can have had what is new.
      classes.add('$uri ${key.substring(0, key.length - 1)}');
      return;
    }
    final owner = key.substring(key.indexOf(' ') + 1).split('.').first;
    var name = key.split('.').last;
    if (name.startsWith(RegExp(r'[\w$]'))) name = name.replaceFirst('=', '');
    // Its parameters tell which of the two it is.
    for (final name in [name, if (name == '-') 'unary-']) {
      _noteMember(uri, owner, name, names, was == null ? {} : members);
    }
  }

  /// Takes note of the declaration [name] in the class [owner], if any.
  void _noteMember(
    String uri,
    String owner,
    String name,
    Set<String> names,
    Set<String> members,
  ) {
    if (owner.isNotEmpty) names.add(name.startsWith('_') ? '$uri $name' : name);
    members.add('$uri $owner.$name');
  }

  /// Adds the libraries of the program that can see one of [touched].
  void _addUsers(Set<String> touched) {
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

  /// Takes all of [changed] and the classes whose supertypes name one of them
  /// for new ones.
  Set<String> _newVersions(Set<String> changed) {
    if (changed.isEmpty) return const {};
    String nameOf(InterfaceElement e) => '${e.library.uri} ${e.name}';
    final found = <InterfaceElement>{}, rest = <InterfaceElement>[];
    for (final l in libraries.own) {
      for (final e in l.declarations.whereType<InterfaceElement>()) {
        changed.contains(nameOf(e)) ? found.add(e) : rest.add(e);
      }
    }
    // A type argument can be one that comes later.
    for (var count = -1; count < found.length;) {
      count = found.length;
      rest.removeWhere(
        (e) => e.allSupertypes.any((t) => _names(t, found)) && found.add(e),
      );
    }
    final versions = numbering!._versions;
    for (final name in found.map(nameOf)) {
      versions[name] = '#${int.parse(versions[name]?.substring(1) ?? '0') + 1}';
    }
    return {...found.map(nameOf), ...changed};
  }

  /// Whether [type] has one of [classes] in it.
  bool _names(DartType type, Set<InterfaceElement> classes) {
    if (type is InterfaceType && classes.contains(type.element)) return true;
    var result = false;
    model.types.mapParts(type.id, (part) {
      result = result || _names(model.type(part), classes);
      return part;
    });
    return result;
  }
}
