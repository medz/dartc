import 'dart:io';
import 'dart:isolate';

import 'package:dartc/compiler_api.dart' show CompileOptions;
import 'package:dartc_compiler/native.dart';
import 'package:dartc_compiler/source.dart';
import 'package:dartc_driver/dartc_driver.dart' show StandardLibraries;

import 'sdk.dart';

// What finds the standard libraries in this package. The standalone compiler
// has them inside and uses none of this.

final Future<(SdkFiles, StandardLibraries)> _files = _readFiles();
final _sources = <Target, Future<SdkSources>>{};

Future<(SdkFiles, StandardLibraries)> _readFiles() async {
  final package = Uri.parse('package:dartc_compiler/heap.dart');
  final file = await Isolate.resolvePackageUri(package);
  if (file == null) throw StateError('$package is missing.');
  final files = readSdkFiles(
    std: Directory.fromUri(file.resolve('../sdk/std/')),
    native: Directory.fromUri(file.resolve('../sdk/native/')),
    heap: Directory.fromUri(file.resolve('src/heap/')),
  );
  return (files, StandardLibraries.read(file.resolve('../../')));
}

/// The standard libraries that come with the compiler, for [target].
Future<SdkSources> packagedSdk([Target target = .macosArm64]) =>
    _sources[target] ??= _files.then(
      (read) => sdkFor(target, read.$1, read.$2),
    );

/// The SDK from this checkout with the program's declarations.
Future<SdkSources> packagedSdkFor(CompileOptions options) async =>
    (await packagedSdk(options.target)).withEnvironment(options.environment);
