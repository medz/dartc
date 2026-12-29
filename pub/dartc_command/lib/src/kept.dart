import 'dart:convert' show jsonEncode;
import 'dart:io';

import 'package:dartc/compiler_api.dart' show hostTarget;
import 'package:dartc_sources/dartc_sources.dart' show Packages;

import 'options.dart';

/// The program of a command that runs one, which stays in `.dart_tool` around
/// its packages until something changes that it was made of.
final class Kept._(
  final Directory _directory,

  /// The file of the program.
  final String program,

  /// The file that says where its packages are.
  final String _configuration,

  /// What decides about it, apart from the files that it is read from.
  final String _made,

  /// Another dartc waits until this is closed.
  final RandomAccessFile _lock,
) {
  /// When this began, less than which the clock of a file system can be behind.
  final _start = DateTime.now().subtract(const Duration(milliseconds: 20));

  late final _record = File('${_directory.path}/record');

  /// Where the program that [options] ask for is kept, or null if it cannot be.
  /// The dartc of a [version] makes the same of the same.
  static Kept? of(CommandOptions options, String version) {
    final CommandOptions(:configuration, :compile, :entry) = options;
    if (configuration == null) return null;
    final source = File(entry.source).absolute.uri.toFilePath();
    final root = File(configuration).absolute.uri.resolve('..').toFilePath();
    final String place;
    if (entry.package case final package?) {
      place = '@$package/${entry.name}';
    } else if (source.startsWith(root)) {
      place = source.substring(root.length);
    } else {
      return null;
    }
    final directory = Directory('$root.dart_tool/dartc/run/$place');
    final compiler = Platform.resolvedExecutable;
    final String real;
    try {
      real = File(source).resolveSymbolicLinksSync();
      if (entry.configuration == null) {
        // What a link leads to has its packages around it.
        final own = Packages.fileAround(real)?.path;
        if (own == null ||
            !FileSystemEntity.identicalSync(own, configuration)) {
          return null;
        }
      }
    } on FileSystemException {
      return null;
    }
    final made = jsonEncode([
      ...[version, _stateOf(compiler), compiler, source, real],
      ...[configuration, _stateOf(configuration)],
      ...[compile.define, compile.enableAsserts, compile.symbols],
      ...[compile.optimize, compile.threads],
    ]);
    try {
      directory.createSync(recursive: true);
      final lock = File('${directory.path}/lock').openSync(mode: .write)
        ..lockSync(.blockingExclusive);
      final end = hostTarget?.system == .windows ? '.exe' : '';
      // Apart, as it can have any name.
      final program = '${directory.path}/program/${entry.name}$end';
      return Kept._(directory, program, configuration, made, lock);
    } on FileSystemException {
      // Not everyone can write to a project.
      return null;
    }
  }

  /// Whether the program is there as it would be made now.
  bool get isFresh {
    if (!_record.existsSync() || !File(program).existsSync()) return false;
    final [made, ...files] = _record.readAsStringSync().split('\n');
    return made == _made &&
        files.every((line) {
          final end = line.indexOf(' ', line.indexOf(' ') + 1);
          return _stateOf(line.substring(end + 1)) == line.substring(0, end);
        });
  }

  /// Makes room for another program. Gives false where that is not possible,
  /// as Windows keeps the file of one that runs.
  bool clear() {
    try {
      for (final file in [_record, File(program)]) {
        if (file.existsSync()) file.deleteSync();
      }
      return true;
    } on FileSystemException {
      return false;
    }
  }

  /// Notes that the program is there and was read from [files].
  void keep(Iterable<String> files) {
    final record = StringBuffer(_made);
    // What is older than the configuration was there before this began, as new
    // as both may be: the packages that dartc just got.
    final got = FileStat.statSync(_configuration).modified;
    for (final file in files) {
      // One that changed meanwhile may have been read before or after.
      final changed = FileStat.statSync(file).modified;
      if (!changed.isBefore(_start) && !changed.isBefore(got)) return;
      record.write('\n${_stateOf(file)} $file');
    }
    _record.writeAsStringSync('$record');
  }

  void close() => _lock.closeSync();

  /// What changes with the file at [path].
  static String _stateOf(String path) {
    final FileStat(:size, :modified) = FileStat.statSync(path);
    return '$size ${modified.microsecondsSinceEpoch}';
  }
}
