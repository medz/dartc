import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartc_assets/dartc_assets.dart';
import 'package:test/test.dart';

/// The start of an ELF shared library for [machine].
Uint8List _elf(int machine, {int type = 3, int osAbi = 0, String? soname}) {
  final name = utf8.encode('${soname ?? ''}\x00');
  // A loaded segment at 0x1000 holds the file. Its dynamic section at 176
  // gives the string table at 224 and the name's offset there.
  final size = soname == null ? 64 : 224 + name.length;
  final data = ByteData(size)
    ..setUint32(0, 0x7f454c46)
    ..setUint8(4, 2)
    ..setUint8(5, 1)
    ..setUint8(7, osAbi)
    ..setUint16(16, type, .little)
    ..setUint16(18, machine, .little);
  if (soname == null) return data.buffer.asUint8List();
  data
    ..setUint64(32, 64, .little)
    ..setUint16(56, 2, .little);
  for (final (at, type, offset, length) in [
    (64, 1, 0, size),
    (120, 2, 176, 48),
  ]) {
    data
      ..setUint32(at, type, .little)
      ..setUint64(at + 8, offset, .little)
      ..setUint64(at + 16, 0x1000 + offset, .little)
      ..setUint64(at + 32, length, .little);
  }
  for (final (at, tag, value) in [(176, 14, 0), (192, 5, 0x1000 + 224)]) {
    data
      ..setUint64(at, tag, .little)
      ..setUint64(at + 8, value, .little);
  }
  return data.buffer.asUint8List()..setAll(224, name);
}

/// The start of a Mach-O arm64 dynamic library, signed if [isSigned].
Uint8List _machO({
  bool isSigned = true,
  int cpu = 0x0100000c,
  String? installName,
  List<int> platforms = const [1],
}) {
  final name = installName == null ? null : utf8.encode(installName);
  final command = name == null ? 0 : (24 + name.length + 8) & -8;
  final size = 24 * platforms.length + (isSigned ? 16 : 0) + command;
  final data = ByteData(32 + size)
    ..setUint32(0, 0xfeedfacf, .little)
    ..setUint32(4, cpu, .little)
    ..setUint32(12, 6, .little)
    ..setUint32(
      16,
      platforms.length + (isSigned ? 1 : 0) + (name == null ? 0 : 1),
      .little,
    )
    ..setUint32(20, size, .little);
  var offset = 32;
  for (final platform in platforms) {
    data
      ..setUint32(offset, 0x32, .little)
      ..setUint32(offset + 4, 24, .little)
      ..setUint32(offset + 8, platform, .little);
    offset += 24;
  }
  if (isSigned) {
    data
      ..setUint32(offset, 0x1d, .little)
      ..setUint32(offset + 4, 16, .little);
  }
  if (name != null) {
    final at = data.lengthInBytes - command;
    data
      ..setUint32(at, 0xd, .little)
      ..setUint32(at + 4, command, .little)
      ..setUint32(at + 8, 24, .little);
    data.buffer.asUint8List().setAll(at + 24, name);
  }
  return data.buffer.asUint8List();
}

late Directory _work;

String _file(String name, Uint8List bytes) =>
    (File('${_work.path}/$name')..writeAsBytesSync(bytes)).path;

AssetAssembly _assemble(
  List<String> ids,
  List<String> options,
  String target,
) => (AssetDemands(parseAssets(options))..ids.addAll(ids)).assemble(target);

void main() {
  setUp(() => _work = Directory.systemTemp.createTempSync('dartc-assets-'));
  tearDown(() => _work.deleteSync(recursive: true));
  group('--asset', _options);
  group('supplies', _supplies);
  group('loader names', _loaderNames);
  group('assembly', _assembly);
  group('assembly', _platforms);
  group('assembly', _conflicts);
  group('assembly', _headers);
  group('placement', _placement);
}

void _options() {
  test('gives a library file, a system library or the process', () {
    final supplies = parseAssets([
      'package:a/a.dart=build/lib a.so',
      'package:b/b.dart=system:libsqlite3.so.0',
      'package:c/c.dart=process',
    ]);
    expect(AssetDemands(supplies).placements, {
      'package:a/a.dart': 'bundled:lib/lib a.so',
      'package:b/b.dart': 'system:libsqlite3.so.0',
      'package:c/c.dart': 'process',
    });
  });

  for (final (options, told) in [
    (['package:a/a.dart'], 'Expected --asset <id>=<supply>'),
    (['=x.so'], 'Expected --asset <id>=<supply>'),
    (['package:a/a.dart='], 'Expected --asset <id>=<supply>'),
    (['package:a/a.dart=system:'], 'Expected a library name'),
    (['a=x.so', 'a=process'], '--asset a is given twice.'),
  ]) {
    test('refuses ${options.join(' ')}', () {
      expect(
        () => parseAssets(options),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            startsWith(told),
          ),
        ),
      );
    });
  }
}

void _loaderNames() {
  test('only bundled ELF names escape dynamic string tokens', () {
    const id = r'package:app/$ORIGIN.dart';
    const original = r'a$LIB.${ORIGIN}x$PLATFORM-$LIB2-$LIB_-$foo.so';
    const placed = r'a@LIB.@{ORIGIN}x@PLATFORM-$LIB2-$LIB_-$foo.so';
    final source = _file(original, _elf(62));
    final demands = AssetDemands(
      parseAssets(['$id=$source', 'system=system:$original']),
    )..ids.addAll([id, 'system']);
    final linux = demands.placementsFor('linux_x64');
    expect(linux[id], 'bundled:lib/$placed');
    expect(linux['system'], 'system:$original');
    expect(demands.placementsFor('linux_arm64'), linux);
    final mac = demands.placementsFor('macos_arm64');
    expect(mac[id], 'bundled:lib/$original');
    expect(
      () => AssetDemands.checked(demands, mac, 'linux_x64'),
      throwsA(isA<AssetFailure>()),
    );
    final assembly = demands.assemble('linux_x64');
    expect(assembly.files.keys, ['lib/$placed']);
    expect(assembly.report, contains('$id: lib/$placed, from $source'));
  });

  test('a literal name cannot alias an escaped placement', () {
    final escaped = _file(r'a$LIB.so', _elf(62));
    final literal = _file('a@LIB.so', _elf(62));
    final supplies = ['a=$escaped', 'b=$literal'];
    expect(_assemble(['a'], supplies, 'linux_x64').files.keys, [
      'lib/a@LIB.so',
    ]);
    expect(
      () => _assemble(['b', 'a'], supplies, 'linux_x64'),
      throwsA(
        isA<AssetFailure>().having(
          (e) => e.message,
          'message',
          r'Assets a (a$LIB.so) and b (a@LIB.so) both place lib/a@LIB.so.',
        ),
      ),
    );
  });
}

void _supplies() {
  test('a native name must encode losslessly as a C string', () {
    final names = {
      'a\u{10000}': const InProcess(),
      'a\uFFFD': const InProcess(),
    };
    expect(AssetDemands(names).placements.keys, orderedEquals(names.keys));
    for (final (supplies, cause) in [
      ({'a\x00b': const InProcess()}, 'NUL'),
      ({'a': SystemLibrary('b\x00c')}, 'NUL'),
      ({'a': LibraryFile('dir\x00/c')}, 'NUL'),
      ({'a\uD800': const InProcess()}, 'unpaired surrogate'),
      ({'a': SystemLibrary('b\uDC00')}, 'unpaired surrogate'),
    ]) {
      expect(
        () => AssetDemands(supplies),
        throwsA(
          isA<AssetFailure>().having(
            (e) => e.message,
            'cause',
            contains(cause),
          ),
        ),
      );
    }
  });

  test('selection and placement must agree even if one is absent', () {
    final source = <String, CodeSupply>{'a': LibraryFile('build/a.so')};
    final demands = AssetDemands(source);
    source['a'] = const InProcess();
    expect(
      AssetDemands.checked(demands, {'a': 'bundled:lib/a.so'}),
      same(demands),
    );
    for (final (selection, placements) in [
      (null, demands.placements),
      (demands, <String, String>{}),
      (demands, {'a': 'process'}),
    ]) {
      expect(
        () => AssetDemands.checked(selection, placements),
        throwsA(
          isA<AssetFailure>().having(
            (e) => e.message,
            'asset',
            contains('Asset a'),
          ),
        ),
      );
    }
  });
}

void _assembly() {
  test('places only referenced supplies and reports every ID', () {
    final library = _file('libx.so', _elf(62));
    final assembly = _assemble(
      ['package:x/x.dart', 'package:y/y.dart', 'package:z/z.dart'],
      [
        'package:x/x.dart=$library',
        'package:w/w.dart=$library',
        'package:y/y.dart=system:liby.so',
        'package:z/z.dart=process',
      ],
      'linux_x64',
    );
    expect(assembly.files.keys, ['lib/libx.so']);
    expect(assembly.report, [
      'package:w/w.dart: not referenced, left out',
      'package:x/x.dart: lib/libx.so, from $library',
      'package:y/y.dart: the system library liby.so',
      'package:z/z.dart: the process',
    ]);
  });

  test('distinguishes unsupplied native symbols and named libraries', () {
    final demands = AssetDemands()
      ..ids.add('package:x/x.dart')
      ..libraries.add('package:y/y.dart');
    final assembly = demands.assemble('linux_x64');
    expect(assembly.files, isEmpty);
    expect(assembly.report, [
      'package:x/x.dart: no supply, looked up in the process',
      'package:y/y.dart: no supply, no named code asset',
    ]);
  });

  test('places every supply when codeAsset may name any', () {
    final demands = AssetDemands(
      parseAssets(['package:x/x.dart=${_file('libx.so', _elf(183))}']),
    )..anyId = true;
    final assembly = demands.assemble('linux_arm64');
    expect(assembly.files.keys, ['lib/libx.so']);
    expect(assembly.report.first, contains('every supply is placed'));
  });

  test('lets two IDs place the same library', () {
    final library = _file('libx.so', _elf(62, osAbi: 3));
    final assembly = _assemble(
      ['a', 'b'],
      ['a=$library', 'b=$library'],
      'linux_x64',
    );
    expect(assembly.files.keys, ['lib/libx.so']);
  });
}

void _platforms() {
  test('a library for both Catalyst and macOS can load on macOS', () {
    final bytes = _machO(platforms: [6, 1]);
    final assembly = _assemble(
      ['a'],
      ['a=${_file('libx.dylib', bytes)}'],
      'macos_arm64',
    );
    expect(assembly.files.keys, ['lib/libx.dylib']);
  });
}

void _conflicts() {
  test('a moved bundle cannot alias a different image by install name', () {
    const install = '/other app/lib/次.dylib';
    final arm = _machO(installName: install);
    final fat = ByteData(32 + arm.length)
      ..setUint32(0, 0xcafebabe)
      ..setUint32(4, 1)
      ..setUint32(8, 0x0100000c)
      ..setUint32(16, 32)
      ..setUint32(20, arm.length);
    final image = fat.buffer.asUint8List()..setAll(32, arm);
    final a = _file('one.dylib', image);
    final b = _file('次.dylib', _machO(installName: install));
    final supplies = ['z=$a', 'a=$b'];
    for (final id in ['a', 'z']) {
      final assembly = _assemble([id], supplies, 'macos_arm64');
      expect(assembly.files, hasLength(1));
    }
    expect(
      () => _assemble(['z', 'a'], supplies, 'macos_arm64'),
      throwsA(
        isA<AssetFailure>().having(
          (e) => e.message,
          'conflicting claims',
          'Asset z (lib/one.dylib) declares install name $install, '
              'which can replace asset a at lib/次.dylib.',
        ),
      ),
    );
  });

  test('a SONAME cannot stand for another placed library', () {
    const soname = r'$ORIGIN/lib/b.so';
    final a = _file('a.so', _elf(62, soname: soname));
    final b = _file('b.so', _elf(62, soname: soname));
    final supplies = ['a=$a', 'b=$b'];
    expect(_assemble(['b'], supplies, 'linux_x64').files, hasLength(1));
    final nested = _file('c.so', _elf(62, soname: r'$ORIGIN/lib/x/lib/b.so'));
    expect(
      _assemble(['b', 'c'], ['b=$b', 'c=$nested'], 'linux_x64').files,
      hasLength(2),
    );
    expect(
      () => _assemble(['a', 'b'], supplies, 'linux_x64'),
      throwsA(
        isA<AssetFailure>().having(
          (e) => e.message,
          'message',
          'Asset a (lib/a.so) declares install name $soname, '
              'which can replace asset b at lib/b.so.',
        ),
      ),
    );
  });

  test('refuses two libraries placed under one name', () {
    Directory('${_work.path}/other').createSync();
    final first = _file('libx.so', _elf(62));
    final second = _file('other/libx.so', _elf(62)..[63] = 1);
    expect(
      () => _assemble(['a', 'b'], ['a=$first', 'b=$second'], 'linux_x64'),
      throwsA(
        isA<AssetFailure>().having(
          (e) => e.message,
          'message',
          'Assets a and b both place lib/libx.so with different contents.',
        ),
      ),
    );
  });
}

void _headers() {
  for (final (name, target, bytes, told) in [
    ('a missing file', 'linux_x64', null, 'does not exist.'),
    (
      'a Mach-O name outside its command',
      'macos_arm64',
      _machO(installName: 'x')..[80] = 32,
      'malformed Mach-O install name',
    ),
    (
      'a FreeBSD library for the right CPU',
      'linux_x64',
      _elf(62, osAbi: 9),
      'ELF x86-64 for OS ABI 9',
    ),
    (
      'a SONAME outside its segment',
      'linux_x64',
      _elf(62, soname: 'x')..[184] = 2,
      'malformed ELF shared library',
    ),
    (
      'another architecture',
      'linux_x64',
      _elf(183),
      'libx is ELF AArch64; linux-x64 needs an ELF x86-64 shared library.',
    ),
    (
      'an ELF file that is no shared library',
      'linux_arm64',
      _elf(183, type: 2),
      'libx is an ELF AArch64 file of type 2',
    ),
    (
      'another system',
      'macos_arm64',
      _elf(183),
      'libx is not a 64-bit Mach-O file; macos-arm64 needs a Mach-O arm64 '
          'dynamic library.',
    ),
    (
      'a Mach-O file for x86-64',
      'macos_arm64',
      _machO(cpu: 0x01000007),
      'libx is Mach-O x86-64',
    ),
    (
      'a Mach-O file for ARM64',
      'macos_x64',
      _machO(),
      'libx is Mach-O arm64; macos-x64 needs a Mach-O x86-64 dynamic library.',
    ),
    (
      'a signed iOS library for the right CPU',
      'macos_arm64',
      _machO(platforms: [2]),
      'Mach-O arm64 for platform 2',
    ),
    (
      'an unsigned Mach-O library',
      'macos_arm64',
      _machO(isSigned: false),
      'libx has no code signature; sign it',
    ),
  ]) {
    test('refuses $name', () {
      final path = bytes == null ? '${_work.path}/libx' : _file('libx', bytes);
      expect(
        () => _assemble(['a'], ['a=$path'], target),
        throwsA(
          isA<AssetFailure>().having(
            (e) => e.message,
            'message',
            allOf(startsWith('Asset a: '), contains(path), contains(told)),
          ),
        ),
      );
    });
  }
}

void _placement() {
  late AssetAssembly assembly;
  late String executable;
  setUp(() {
    assembly = _assemble(
      ['a'],
      ['a=${_file('libx.so', _elf(62))}'],
      'linux_x64',
    );
    executable = '${_work.path}/out/program';
    Directory('${_work.path}/out').createSync();
  });

  test('replaces a file of the same name once the executable is out', () async {
    final library = File('${_work.path}/out/lib/libx.so')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    await expectLater(
      assembly.placeBeside(executable, () async => throw StateError('full')),
      throwsStateError,
    );
    expect(library.readAsStringSync(), 'old');
    expect(library.parent.listSync(), hasLength(1));
    await assembly.placeBeside(executable, () async {});
    expect(library.readAsBytesSync(), _elf(62));
  });

  test('distinct names must also be distinct on the output volume', () async {
    Directory('${_work.path}/other').createSync();
    final upper = _file('other/LIBX.so', _elf(62)..[63] = 1);
    final both = _assemble(
      ['a', 'b'],
      ['a=${_work.path}/libx.so', 'b=$upper'],
      'linux_x64',
    );
    final directory = Directory('${_work.path}/out/lib');
    if (File('${_work.path}/LIBX.so').existsSync()) {
      await expectLater(
        both.placeBeside(executable, () async => fail('published')),
        throwsA(isA<AssetFailure>()),
      );
      expect(directory.listSync(), isEmpty);
    } else {
      await both.placeBeside(executable, () async {});
      expect(File('${directory.path}/libx.so').readAsBytesSync().last, 0);
      expect(File('${directory.path}/LIBX.so').readAsBytesSync().last, 1);
    }
  });

  test('a directory in the way is told before the executable is out', () async {
    final destination = Directory('${_work.path}/out/lib/libx.so')
      ..createSync(recursive: true);
    await expectLater(
      assembly.placeBeside(executable, () async => fail('published')),
      throwsA(
        isA<AssetFailure>().having(
          (e) => e.message,
          'message',
          allOf(
            startsWith('Asset a: '),
            contains('lib/libx.so'),
            contains(destination.path),
            endsWith('it is a directory'),
          ),
        ),
      ),
    );
    expect(destination.parent.listSync().map((f) => f.path), [
      destination.path,
    ]);
    expect(destination.existsSync(), isTrue);
  });
}
