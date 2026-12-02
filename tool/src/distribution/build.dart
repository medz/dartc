import 'dart:io';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/driver.dart';
import 'package:dartc_compiler/source.dart';

import '../compact/archive.dart';
import '../compact/compiler.dart';
import '../compact/identity.dart';
import '../compact/plan.dart';
import '../compact/sdk.dart';
import '../compact/train_host.dart';
import 'deliver.dart';
import 'image_sections.dart';
import 'resource.dart';
import 'standalone.dart';

/// Largest code section permitted in a distributed compiler.
const _textBudget = 3 * 1024 * 1024;

final class _Build(
  final Target target,
  final SdkSources sdk,
  final CompactCompiler compiler,
  final HostCode methods,
);

/// Trains a native compiler on complete compilations, then emits all hosts.
Future<void> buildDistribution(
  File library,
  File command,
  Directory work,
  Directory assets,
  Directory downloads,
) async {
  final host = hostTarget;
  if (host == null) throw UnsupportedError('Cannot train dartc on this host.');
  final profiles = await _train(host, library, command, work);
  final archive = CompactArchive(), plans = <_Build>[];
  for (final target in Target.values) {
    plans.add(await _plan(library, target, profiles, archive, command: false));
  }
  final pool = archive.bodyPool(), compiled = <ShareableImage>[];
  final sdks = <Target, SdkSources>{};
  for (final build in plans) {
    final code = build.compiler.emit(
      archive,
      build.methods,
      pool,
      build.sdk,
      build.target,
    );
    sdks[build.target] = build.sdk;
    compiled.add(
      ShareableImage(
        build.target,
        code,
        archive.header(build.methods, pool.offsets),
      ),
    );
  }
  await writeLibraries(
    compiled,
    MethodBodies(pool.bytes, pool.offsets),
    sdks,
    decoderSource: await File('hook/src/lzma2.dart').readAsString(),
    work: work,
    output: assets,
    textBudget: _textBudget,
  );
  for (final target in Target.values) {
    await _writeCommand(command, target, profiles, downloads);
  }
}

Future<List<PortableProfile>> _train(
  Target target,
  File library,
  File command,
  Directory work,
) async {
  final sdk = await _sdk(target);
  final compiler = await lowerCompiler(
    library.path,
    sdk,
    CompileOptions(target: target),
    standalone: false,
  );
  return trainHost(compiler, sdk, target, work, [
    File('tool/unicode_properties.dart'),
    File('tool/expect.dart'),
    command,
  ]);
}

Future<SdkSources> _sdk(Target target) async =>
    compactSdk(await packagedSdk(target), Directory('src/sdk/compact'));

Future<_Build> _plan(
  File entry,
  Target target,
  List<PortableProfile> profiles,
  CompactArchive archive, {
  required bool command,
}) async {
  final sdk = await _sdk(target), options = CompileOptions(target: target);
  final lowered = await lowerCompiler(
    entry.path,
    sdk,
    options,
    standalone: command,
  );
  // Branch veneers, entry adapters and the library loader also occupy .text.
  const adapters = 40600;
  final (:compiler, :native) = placeCompiler(
    lowered,
    target,
    profiles,
    budget: _textBudget,
    reserved:
        adapters + (target.architecture == Architecture.x64 ? 28672 : 24576),
  );
  final cold = {
    for (final f in compiler.module.functions)
      if (!native.contains(f.name)) f.name,
  };
  return _Build(target, sdk, compiler, archive.add(compiler.module, cold));
}

Future<void> _writeCommand(
  File entry,
  Target target,
  List<PortableProfile> profiles,
  Directory downloads,
) async {
  final archive = CompactArchive();
  final build = await _plan(entry, target, profiles, archive, command: true);
  final code = build.compiler.emit(
    archive,
    build.methods,
    archive.bodyPool(),
    build.sdk,
    target,
  );
  final bytes = linkProgram(code, 'dartc', CompileOptions(target: target));
  final text = imageSections(
    bytes,
  )[target.system == OperatingSystem.macos ? '__TEXT,__text' : '.text']!.size;
  if (text > _textBudget) {
    throw StateError(
      '${target.label} CLI .text is $text bytes (limit $_textBudget).',
    );
  }
  final executable = File.fromUri(
    downloads.uri.resolve('${target.label}/dartc'),
  );
  final download = File.fromUri(
    downloads.uri.resolve('dartc-${target.label}.tar.xz'),
  );
  await writeStandaloneFiles(bytes, executable: executable, download: download);
  stdout.writeln(
    '${target.label} CLI: ${bytes.length} bytes, $text bytes of code.',
  );
}
