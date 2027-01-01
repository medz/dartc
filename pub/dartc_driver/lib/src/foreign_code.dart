part of '../dartc_driver.dart';

/// Where functions and variables of C are that the linker binds.
const _cLibrary = 'c';

/// The objects of C among the assets of a program, and what it uses of them.
final class _ForeignCode._(
  final Map<String, LibraryFile> _files,
  final InputLink _link,
) {
  late final _ids = _files.keys.toList();

  /// Null if no asset is an object or a library of objects.
  static _ForeignCode? of(AssetDemands? demands, Target target) {
    final files = demands?.linked ?? const {};
    if (files.isEmpty) return null;
    final platform = platformOf(target);
    return _ForeignCode._(
      files,
      platform.chooseFrom([
        for (final file in files.values)
          platform.readInput(() => file.contents, file.name),
      ]),
    );
  }

  /// What [read] gives of the asset [id].
  static T _reading<T>(String id, T Function() read) {
    try {
      return read();
    } on ImageError catch (error) {
      throw AssetFailure('Asset $id: ${error.message}');
    } on RangeError {
      throw AssetFailure('Asset $id: the file is damaged.');
    }
  }

  bool holds(String id) => _files.containsKey(id);
  String fileOf(String id) => _files[id]!.name;
  bool defines(String id, String name) => _reading(
    id,
    () => _link.libraries[_ids.indexOf(id)].defining.containsKey(name),
  );

  /// What stands for the function or variable [name] of the asset [id].
  Declaration declare(String id, String name) =>
      Declaration(library: _cLibrary, name: '${_ids.indexOf(id)}.$name');

  /// Adds to [uses] what the code of C needs of the C library, which then starts
  /// the program.
  void addSystemUses(List<SystemUse> uses) {
    for (final MapEntry(key: library, value: names) in _link.ofSystem.entries) {
      final file = _files[_ids[_link.libraries.indexOf(library)]]!;
      for (final name in names) {
        uses.add(SystemUse(name, file.path));
      }
    }
  }

  /// Takes what [bodies] still use after all optimizations.
  void select(Iterable<MirFunction> bodies) {
    for (final body in bodies) {
      for (final declaration in body.callees) {
        if (declaration.library == _cLibrary) _need(declaration);
      }
    }
  }

  void _need(Declaration declaration) {
    final name = declaration.name, dot = name.indexOf('.');
    final number = int.parse(name.substring(0, dot));
    _reading(
      _ids[number],
      () => _link.need(
        _link.libraries[number],
        name.substring(dot + 1),
        _serviceSymbol(declaration),
      ),
    );
  }

  NativeObject joinedTo(NativeObject program) {
    try {
      return program.joining(_link.link());
    } on ImageError catch (error) {
      throw AssetFailure(error.message);
    }
  }
}
