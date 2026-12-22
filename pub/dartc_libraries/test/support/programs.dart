import 'dart:io';

import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/analysis/session.dart';

import 'rewrite.dart';
import 'vm.dart';

const _package = 'package:dartc_libraries';

/// Runs ordinary programs on the Dart VM with our dart:core and
/// dart:collection. The VM brings its own dart:core, so ours and the programs
/// are written out again with other names. A class of ours without code yet is
/// taken from the VM.
final class VmPrograms._(final File _config, final AnalysisSession _session) {
  static const _names = {'core', 'collection', 'iterables'};

  static Future<VmPrograms> create(AnalysisSession session) async {
    final programs = VmPrograms._(await openOnVm(), session);
    for (final name in _names) {
      await programs._write(name);
    }
    return programs;
  }

  Directory get _directory => _config.parent;

  static String _uriOf(String uri) {
    final name = uri.split(':').last;
    return uri.startsWith('dart:') && _names.contains(name)
        ? '$_package/$name/$name.dart'
        : uri;
  }

  Future<void> _write(String name) async {
    final directory = Directory('${_directory.path}/lib/$name');
    directory
      ..deleteSync(recursive: true)
      ..createSync();
    final library = await _session.getLibraryByUri(
      name == 'iterables' ? '$_package/$name/$name.dart' : 'dart:$name',
    );
    final resolved = await _session.getResolvedLibraryByElement(
      (library as LibraryElementResult).element,
    );
    for (final unit in (resolved as ResolvedLibraryResult).units) {
      var text = rewriteUnit(unit, uriOf: _uriOf, program: false);
      if (!unit.isPart && name != 'core') {
        // The names of our dart:core hide those of the VM.
        text = text.replaceFirst(
          'import ',
          "import '$_package/core/core.dart';\nimport ",
        );
      }
      final file = unit.path.split('/').last;
      File('${directory.path}/$file').writeAsStringSync(text);
    }
  }

  /// Runs the program at [path] with asserts and returns its result.
  Future<ProcessResult> run(String path) async {
    final file = File(path).absolute.path;
    final unit = await _session.getResolvedUnit(file) as ResolvedUnitResult;
    final text = rewriteUnit(unit, uriOf: _uriOf, program: true);
    final copy = File('${_directory.path}/${file.split('/').last}')
      ..writeAsStringSync("import '$_package/core/core.dart';\n$text");
    return Process.run(Platform.resolvedExecutable, [
      '--enable-asserts',
      '--packages=${_config.path}',
      copy.path,
    ]);
  }

  void dispose() => _directory.deleteSync(recursive: true);
}
