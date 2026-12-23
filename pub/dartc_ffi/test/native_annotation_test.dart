import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:dartc_ffi/dartc_ffi.dart';
import 'package:test/test.dart';

/// The library at [path], resolved with the running SDK.
Future<LibraryElement> _resolve(String path) async {
  final context = AnalysisContextCollection(includedPaths: [path])
      .contextFor(path);
  final result = await context.currentSession.getResolvedLibrary(path);
  return (result as ResolvedLibraryResult).element;
}

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-ffi-'));
  tearDown(() => work.deleteSync(recursive: true));

  Future<Map<String, ({String symbol, String asset, bool isLeaf})?>>
  annotations(String text) async {
    final path = '${work.path}/natives.dart';
    File(path).writeAsStringSync(text);
    final library = await _resolve(path);
    return {
      for (final function in library.topLevelFunctions)
        function.name!: nativeAnnotation(function),
    };
  }

  test('a mapping uses the public Abi constant, including an alias', () async {
    final file = File('${work.path}/mapping.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
const alias = Abi.macosArm64;
@AbiSpecificIntegerMapping({
  Abi.linuxArm64: Int16(), Abi.linuxX64: Uint32(), alias: Int8(),
})
final class Tag extends AbiSpecificInteger { const Tag(); }
''');
    final type = (await _resolve(file.path)).getClass('Tag')!.thisType;
    for (final (types, size, signed) in [
      (NativeTypes(.macosArm64), 1, true),
      (NativeTypes(.linuxArm64), 2, true),
      (NativeTypes(.linuxX64), 4, false),
    ]) {
      final integer = types.of(type) as NativeInteger;
      expect((integer.size, integer.isSigned), (size, signed));
    }
  });

  const natives = '''
import 'dart:ffi';

@Native<Void Function()>()
external void plain();

@Native<Void Function()>(assetId: 'own', symbol: 'c_named', isLeaf: true)
external void named();

void notNative() {}
''';

  test('the asset ID is the library URI by default', () async {
    final uri = Uri.file('${work.path}/natives.dart').toString();
    expect(await annotations(natives), {
      'plain': (symbol: 'plain', asset: uri, isLeaf: false),
      'named': (symbol: 'c_named', asset: 'own', isLeaf: true),
      'notNative': null,
    });
  });

  test('@DefaultAsset gives the ID where assetId does not', () async {
    expect(
      await annotations("@DefaultAsset('package:a/a')\nlibrary;\n$natives"),
      {
        'plain': (symbol: 'plain', asset: 'package:a/a', isLeaf: false),
        'named': (symbol: 'c_named', asset: 'own', isLeaf: true),
        'notNative': null,
      },
    );
  });
}
