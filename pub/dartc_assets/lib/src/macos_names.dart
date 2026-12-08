import 'dart:io';

import 'build_options.dart';

/// Makes the bundled [dylibs], which are in one folder, find each other
/// there, and signs them again, as `dart build` does on macOS. Each install
/// name becomes `@loader_path/<file>`, so the program needs no search path.
Future<void> relinkDylibs(List<File> dylibs) async {
  final names = <String, String>{
    for (final dylib in dylibs)
      ?await _installName(dylib): '@loader_path/${_fileName(dylib)}',
  };
  for (final dylib in dylibs) {
    await _run('install_name_tool', [
      '-id',
      '@loader_path/${_fileName(dylib)}',
      for (final MapEntry(:key, :value) in names.entries) ...[
        '-change',
        key,
        value,
      ],
      dylib.path,
    ]);
    await _run('codesign', ['--force', '--sign', '-', dylib.path]);
  }
}

String _fileName(File file) => file.uri.pathSegments.last;

/// The install name of [dylib], if it has one.
Future<String?> _installName(File dylib) async {
  final lines = (await _run('otool', ['-D', dylib.path])).trim().split('\n');
  return lines.skip(1).where((line) => !line.endsWith(':')).lastOrNull?.trim();
}

Future<String> _run(String tool, List<String> arguments) async {
  final ProcessResult result;
  try {
    result = await Process.run(tool, arguments);
  } on ProcessException catch (error) {
    throw BuildRefusal(
      'Bundling macOS libraries needs $tool of the Xcode command line tools: '
      '${error.message}',
    );
  }
  if (result.exitCode != 0) {
    throw BuildRefusal('$tool ${arguments.join(' ')} failed: ${result.stderr}');
  }
  return result.stdout as String;
}
