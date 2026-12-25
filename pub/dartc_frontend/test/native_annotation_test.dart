import 'dart:io';

import 'package:dartc_ffi/dartc_ffi.dart' show NativeInteger;
import 'package:dartc_sources/dartc_sources.dart';
import 'package:dartc_frontend/dartc_frontend.dart';
import 'package:test/test.dart';

final _standard = StandardLibraries.read(
  Directory.current.uri.resolve('../../'),
);

/// The library at [path].
LibraryElement _read(String path) =>
    Model(Program.load(path, _standard).tables).root;

void main() {
  late Directory work;
  setUp(() => work = Directory.systemTemp.createTempSync('dartc-ffi-'));
  tearDown(() => work.deleteSync(recursive: true));

  Map<String, ({String symbol, String asset, bool isLeaf})?> annotations(
    String text,
  ) {
    final path = '${work.path}/natives.dart';
    File(path).writeAsStringSync(text);
    final library = _read(path);
    return {
      for (final function
          in library.declarations.whereType<TopLevelFunctionElement>())
        function.name: nativeAnnotation(function),
    };
  }

  test('a mapping uses the public Abi constant, including an alias', () {
    final file = File('${work.path}/mapping.dart')
      ..writeAsStringSync('''
import 'dart:ffi';
const alias = Abi.macosArm64;
@AbiSpecificIntegerMapping({
  Abi.linuxArm64: Int16(), Abi.linuxX64: Uint32(), alias: Int8(),
})
final class Tag extends AbiSpecificInteger { const Tag(); }
''');
    final type = _read(file.path).declarations
        .whereType<ClassElement>()
        .single
        .thisType;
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

  test('the asset ID is the library URI by default', () {
    final uri = Uri.file('${work.path}/natives.dart').toString();
    expect(annotations(natives), {
      'plain': (symbol: 'plain', asset: uri, isLeaf: false),
      'named': (symbol: 'c_named', asset: 'own', isLeaf: true),
      'notNative': null,
    });
  });

  test('@DefaultAsset gives the ID where assetId does not', () {
    expect(annotations("@DefaultAsset('package:a/a')\nlibrary;\n$natives"), {
      'plain': (symbol: 'plain', asset: 'package:a/a', isLeaf: false),
      'named': (symbol: 'c_named', asset: 'own', isLeaf: true),
      'notNative': null,
    });
  });
}
