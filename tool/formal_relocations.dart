part of 'formal.dart';

var _relocated = 0;
var _images = 0;

Uint8List _relocatedText(TextSection text, Map<String, int> symbols) {
  final bytes = Uint8List.fromList(text.bytes);
  NativeObject(
    text,
  ).relocate(bytes, symbols, textOffset: 0, textAddress: 0, constantsOffset: 0);
  return bytes;
}

/// Two uses share one ADRP. Check the actual sites after a prefix, the
/// normalized instruction and addend, and the displacement after linking.
String _relocations() {
  final out = StringBuffer(
    'import dartc.object.relocations\nopen relocations\n',
  );
  final random = Random(5);
  String ref(Relocation r) =>
      '⟨${r.offset}, "${r.kind.name}", "${r.symbol}", ${r.addend}⟩';
  for (final (scale, store) in [
    (0, 0x39000000),
    (1, 0x79000000),
    (2, 0xb9000000),
    (3, 0xf9000000),
    (4, 0x3d800000),
  ]) {
    final width = 1 << scale;
    for (final (address, field) in [
      (0x1000, 4095),
      (4096 - width, 0),
      (4096 - 2 * width, 1),
      if (scale > 0) (4096 - width, 1),
      for (var i = 0; i < 8; i++)
        (random.nextInt(2048) * width, random.nextInt(2048)),
    ]) {
      final at = 4 * random.nextInt(16);
      final prefix = TextSection(Uint8List(at), const {}, const []);
      final input = ByteData(12)
        ..setUint32(0, 0x90000001, .little)
        ..setUint32(4, store | 0x20 | field << 10, .little)
        ..setUint32(8, store | 0x400022 | field << 10, .little);
      final site = AddressSite(0, 'data', [4, 8]);
      final text = TextSection.assemble([
        Fragment('f', input.buffer.asUint8List(), const [], [site]),
      ], prefix: prefix);
      final normalized = ByteData.sublistView(text.bytes);
      final linked = ByteData.sublistView(
        _relocatedText(text, {site.symbol: address}),
      );
      final [high, first, second] = text.relocations;
      for (final (low, use) in [(first, 4), (second, 8)]) {
        _relocated++;
        out.writeln(
          'example : accepts "${site.symbol}" ${at + site.offset} ${at + use} '
          '${input.getUint32(use, .little)} '
          '${normalized.getUint32(at + use, .little)} $address '
          '${linked.getUint32(at + use, .little)} ${ref(high)} ${ref(low)} '
          '= true := by decide +kernel',
        );
      }
    }
  }
  _dependencies(out);
  return out.toString();
}

void _dependencies(StringBuffer out) {
  for (final target in [Target.linuxArm64, Target.linuxX64]) {
    for (final imports in [
      {
        'mmap': true,
        'memmove': true,
        'memset': true,
        'getrlimit': true,
        'open': true,
        'ioctl': true,
        'close': true,
        'pthread_getattr_np': true,
        'write': true,
      },
      {'write': true, 'cos': false},
      {'dlsym': false},
    ]) {
      final Assembler a = target == Target.linuxArm64
          ? Arm64Assembler()
          : X64Assembler();
      for (final symbol in imports.keys) {
        a.call(symbol);
      }
      a.ret();
      final code = NativeObject(
        a.finish({'entry': 0}).text,
        externals: imports.keys,
      );
      final image = linkNativeExecutable(
        code,
        target,
        entry: 'entry',
        identifier: 'imports',
        namesFunctions: false,
      );
      final names = _needed(image).map((n) => '"$n"').toList();
      out.writeln(
        'example : dependencies ${imports.values.toList()} $names = true := by decide +kernel',
      );
      _images++;
    }
  }
  _rewrote(_images, 'ELF dependencies');
}

/// Read the program headers as the loader does. Section names and linker
/// internals play no role in locating the dynamic strings.
List<String> _needed(Uint8List image) {
  final elf = ByteData.sublistView(image);
  int word(int at) => elf.getUint64(at, .little);
  final headers = [
    for (var i = 0; i < elf.getUint16(56, .little); i++)
      word(32) + i * elf.getUint16(54, .little),
  ];
  final dynamic = headers.singleWhere((p) => elf.getUint32(p, .little) == 2);
  final tags = [
    for (var at = word(dynamic + 8); word(at) != 0; at += 16)
      (word(at), word(at + 8)),
  ];
  final strings = tags.singleWhere((t) => t.$1 == 5).$2;
  final segment = headers.singleWhere(
    (p) =>
        elf.getUint32(p, .little) == 1 &&
        strings >= word(p + 16) &&
        strings < word(p + 16) + word(p + 32),
  );
  final base = strings - word(segment + 16) + word(segment + 8);
  return [
    for (final (kind, offset) in tags)
      if (kind == 1)
        String.fromCharCodes(
          image,
          base + offset,
          image.indexOf(0, base + offset),
        ),
  ];
}
