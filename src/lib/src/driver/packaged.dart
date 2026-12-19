import 'dart:io';
import 'dart:isolate';

import 'package:dartc/compiler_api.dart' show CompileOptions;
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';

import 'sdk.dart';

// What finds the standard libraries in this package. The standalone compiler
// has them inside and uses none of this.

final Future<SdkFiles> _files = _readFiles();
final _sources = <Target, Future<SdkSources>>{};

Future<SdkFiles> _readFiles() async {
  final package = Uri.parse('package:dartc_compiler/heap.dart');
  final file = await Isolate.resolvePackageUri(package);
  if (file == null) throw StateError('$package is missing.');
  return readSdkFiles(
    std: Directory.fromUri(file.resolve('../sdk/std/')),
    native: Directory.fromUri(file.resolve('../sdk/native/')),
    heap: Directory.fromUri(file.resolve('src/heap/')),
  );
}

/// The sources of the SDK that come with this package.
Future<SdkFiles> packagedSdkFiles() => _files;

/// The standard libraries that come with the compiler, for [target].
Future<SdkSources> packagedSdk([Target target = .macosArm64]) =>
    _sources[target] ??= _files.then((files) => sdkFor(target, files));

/// The SDK from this checkout with the program's declarations.
Future<SdkSources> packagedSdkFor(CompileOptions options) async =>
    (await packagedSdk(options.target)).withEnvironment(options.environment);
