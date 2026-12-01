import 'dart:io';

import 'package:dartc/compiler_api.dart';

import 'build.dart' show buildCompiler;
import 'src/embedded.dart';
import 'src/package.dart';
import 'src/size.dart';

/// Builds the compiler libraries shipped in the pub package.
Future<void> main(List<String> arguments) async {
  if (arguments.isNotEmpty) {
    stderr.writeln('Usage: dart run tool/release.dart');
    exitCode = 64;
    return;
  }
  final compiler = File('build/dartc');
  await buildCompiler(compiler);
  final entry = await writeEmbedded(
    'library',
    '''
import 'dart:ffi';
import 'package:dartc/interop.dart';
import 'package:dartc_compiler/src/driver/bridge.dart';
''',
    '''
@Export<Void Function(Pointer<Uint8>, IntPtr, Pointer<UintPtr>)>(
  symbol: 'dartc_invoke',
)
void invoke(Pointer<Uint8> request, int length, Pointer<UintPtr> out) =>
    invokeCompiler(request, length, out, () => sdkFiles);
''',
  );

  for (final target in Target.values) {
    final mac = target.system == OperatingSystem.macos;
    final name = mac ? 'libdartc.dylib' : 'libdartc.so';
    final output = File('native/${target.label}/$name');
    output.parent.createSync(recursive: true);
    stdout.writeln('Building ${output.path} with dartc.');
    final process = await Process.start(compiler.path, [
      entry.path,
      '--kind=shared',
      '--target=${target.label}',
      if (mac) '--install-name=@rpath/$name',
      '-o',
      output.path,
    ], mode: ProcessStartMode.inheritStdio);
    final status = await process.exitCode;
    if (status != 0) {
      exitCode = status;
      return;
    }
    reportBuilt(output);
  }
  await packRelease();
}
