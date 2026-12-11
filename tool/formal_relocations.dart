part of 'formal.dart';

var _relocated = 0;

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
        NativeObject(text).linkedText(0, {site.symbol: address}),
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
  return out.toString();
}
