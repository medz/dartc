import 'dart:io';
import 'dart:typed_data';

import 'package:dartc/compiler_api.dart';
import 'package:dartc_compiler/image.dart';
import 'package:dartc_compiler/source.dart';

import '../../../hook/src/recipes.dart';
import 'decoder.dart';
import 'image_sections.dart';
import 'install_recipe.dart';
import 'release_image.dart';
import 'resource.dart';
import 'wire.dart';

/// Cross-links the three libraries and factors out records shared between them.
Future<void> writeLibraries(
  List<ShareableImage> hosts,
  MethodBodies bodies,
  Map<Target, SdkSources> compilerSdks, {
  required String decoderSource,
  required Directory work,
  required Directory output,
  required int textBudget,
}) async {
  final resources = CompilerResource.pack(hosts, bodies);
  final raw = ResourceWire.raw(resources.pool);
  final packed = ResourceWire.packed(await _compress(raw.bytes, work), raw);
  final image = ReleaseImage(resources, raw, packed);
  await output.create(recursive: true);
  await File.fromUri(output.uri.resolve('dartc.resource'))
      .writeAsBytes(packed.bytes);
  final plans = <String, Uint8List>{};
  for (final host in hosts) {
    final target = host.target;
    final decoder = await compileResourceDecoder(
      target,
      compilerSdks[target]!,
      decoderSource,
      work,
    );
    final library = image.sharedLibrary(host.code, target, decoder);
    final mac = target.system == OperatingSystem.macos;
    final name = mac ? 'libdartc.dylib' : 'libdartc.so';
    final linked = mac
        ? linkMachoLibrary(host.code, name: '@rpath/$name', identifier: name)
        : linkElfLibrary(host.code, name: name);
    final text = imageSections(library)[mac ? '__TEXT,__text' : '.text']!.size;
    if (text > textBudget) {
      throw StateError(
        '${target.label} compiler .text is $text bytes (limit $textBudget).',
      );
    }
    final recipe = installationRecipe(
      target,
      host.code,
      resources.hosts[target]!,
      rawLibrary: library,
      linkedLibrary: linked,
    );
    final dir = Directory.fromUri(output.uri.resolve('${target.label}/'));
    await dir.create(recursive: true);
    await File.fromUri(dir.uri.resolve(name)).writeAsBytes(library);
    plans[target.label] = recipe;
    stdout.writeln(
      '${target.label}: ${library.length} bytes, $text bytes of code.',
    );
  }
  final plansWire = ResourceWire.raw(encodeRecipes(plans));
  final packedPlans = ResourceWire.packed(
    await _compress(plansWire.bytes, work),
    plansWire,
  );
  await File.fromUri(output.uri.resolve('dartc.install'))
      .writeAsBytes(packedPlans.bytes);
}

/// The decoder also uses its output window as its dictionary.
Future<Uint8List> _compress(Uint8List input, Directory work) async {
  final source = File.fromUri(work.uri.resolve('resource.raw'));
  await source.writeAsBytes(input);
  final encoded = await Process.run('xz', [
    '--format=raw',
    '--threads=1',
    '--lzma2=preset=8e,lc=3,lp=0,pb=2',
    '--stdout',
    source.absolute.path,
  ], stdoutEncoding: null);
  if (encoded.exitCode != 0) {
    throw ProcessException(
      'xz',
      [source.path],
      encoded.stderr as String,
      encoded.exitCode,
    );
  }
  return Uint8List.fromList(encoded.stdout as List<int>);
}
