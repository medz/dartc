import 'dart:typed_data';

import 'package:dartc_compiler/emit.dart';
import 'package:dartc_compiler/image.dart';
import 'package:dartc_compiler/lir.dart';
import 'package:test/test.dart';

/// A program that reads what identifies it.
LirModule _module(int value) {
  final block = LirBlock();
  block
    ..add(SymbolAddress(buildIdSymbol))
    ..end(Return(block.add(ConstInt(value))));
  return LirModule(
    functions: [
      LirFunction('main', LirSignature([], .i64), [block]),
    ],
  );
}

/// The 16 bytes after the first place where [bytes] has [header].
List<int> _after(Uint8List bytes, List<int> header) {
  for (var i = 0; i + header.length + 16 <= bytes.length; i++) {
    var found = true;
    for (var j = 0; j < header.length && found; j++) {
      found = bytes[i + j] == header[j];
    }
    if (found) return bytes.sublist(i + header.length, i + header.length + 16);
  }
  throw StateError('No $header.');
}

/// The build ID in the note that tools read.
List<int> _note(Uint8List elf) =>
    _after(elf, [4, 0, 0, 0, 16, 0, 0, 0, 3, 0, 0, 0, 0x47, 0x4e, 0x55, 0]);

/// What LC_UUID has.
List<int> _uuid(Uint8List macho) => _after(macho, [0x1b, 0, 0, 0, 24, 0, 0, 0]);

void main() {
  test('builds of the same program agree, and others differ', () {
    final code = emitCode(_module(1));
    expect(code.buildId, hasLength(16));
    expect(emitCode(_module(1)).buildId, code.buildId);
    expect(emitCode(_module(2)).buildId, isNot(code.buildId));
    expect(
      emitCode(_module(1), target: .linuxX64).buildId,
      isNot(code.buildId),
    );
  });

  test('the recorded build ID covers every serialized field in order', () {
    String id({bool extended = false}) {
      final bytes = EmittedCode.identify(
        Uint8List.fromList(List.generate(68, (i) => i)),
        [Relocation(4, .call26, 'f', -4), Relocation(12, .pageOffset12, 'λ')],
        data: {
          'a': Uint8List.fromList([0, 255]),
          'β': Uint8List.fromList([17]),
        },
        tables: {
          't': ['λ', 'f'],
        },
        objects: {
          'o': EmittedObject(
            Uint8List(24)..setAll(16, [65, 0, 255]),
            {0: 'f', 8: 'λ'},
            writable: true,
            addends: {8: -7},
          ),
          'empty': EmittedObject(Uint8List(0), {}, writable: false),
        },
        libraries: extended ? {'f': 'system.β', 'λ': 'other'} : {},
        weakExternals: extended ? {'λ', 'weak'} : {},
        alignment: extended ? 4096 : 16,
      );
      return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    }

    expect(id(), 'a96190d22d95183b5abef2a5e15389a6');
    expect(id(extended: true), '668075697b0d5207acbe2c26f44c2c09');
  });

  test('what is in one part is not taken for what is in another', () {
    Uint8List id({
      Map<String, Uint8List> data = const {},
      Map<String, List<String>> tables = const {},
    }) => EmittedCode.identify(
      Uint8List(4),
      const [],
      data: data,
      tables: tables,
      objects: const {},
    );
    expect(
      id(
        data: {
          'a': Uint8List.fromList([0x62]),
        },
      ),
      isNot(
        id(
          tables: {
            'a': ['b'],
          },
        ),
      ),
    );
  });

  test('the program finds what tools find', () {
    final code = emitCode(_module(1));
    expect(code.data[buildIdSymbol], code.buildId);
    for (final namesFunctions in [false, true]) {
      final elf = linkElf(code, entry: 'main', namesFunctions: namesFunctions);
      expect(_note(elf), code.buildId);
      final macho = linkMacho(
        code,
        entry: 'main',
        identifier: 'x',
        namesFunctions: namesFunctions,
      );
      expect(_uuid(macho), code.buildId);
    }
    expect(_note(linkElfLibrary(code, name: 'libx.so')), code.buildId);
    final library = linkMachoLibrary(code, name: 'x', identifier: 'x');
    expect(_uuid(library), code.buildId);
  });

  test('programs that do not ask have no bytes for it', () {
    final block = LirBlock()..end(Return(null));
    final code = emitCode(
      LirModule(
        functions: [
          LirFunction('main', LirSignature([], null), [block]),
        ],
      ),
    );
    expect(code.data.containsKey(buildIdSymbol), isFalse);
    expect(_note(linkElf(code, entry: 'main')), code.buildId);
  });
}
