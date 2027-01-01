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
        for (final MapEntry(key: id, value: file) in files.entries)
          _reading(id, () => platform.readInput(file.contents, file.name)),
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
  bool defines(String id, String name) =>
      _link.libraries[_ids.indexOf(id)].defining.containsKey(name);

  /// What stands for the function or variable [name] of the asset [id].
  Declaration declare(String id, String name) =>
      Declaration(library: _cLibrary, name: '${_ids.indexOf(id)}.$name');

  /// Whether the code of C needs the C library, which then starts the program.
  bool get needsSystem => _link.missing.isNotEmpty;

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
