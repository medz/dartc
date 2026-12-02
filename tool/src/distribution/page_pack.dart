import 'dart:typed_data';

import 'boot/page_format.dart';
import 'page_image.dart';
import 'page_records.dart';

typedef PageCompressor = Future<Uint8List> Function(Uint8List data);

/// The whole program shares its startup pages across every command. The
/// remaining immutable pages form one group. Mutable pages are ready at entry.
Future<Uint8List> encodePages(
  PageImage image,
  Set<int> startup, {
  required PageCompressor slow,
  required PageCompressor fast,
}) async {
  final records = pageRecords(image);
  final hot = [
    for (final p in startup)
      if (p < image.sealedPages) p,
  ];
  final groups = [
    hot,
    [
      for (var i = 0; i < image.sealedPages; i++)
        if (!startup.contains(i)) i,
    ],
    [for (var i = image.sealedPages; i < image.pages; i++) i],
  ];
  final lengths = <int>[], data = <Uint8List>[];
  for (final (i, group) in groups.indexed) {
    final raw = recordPageGroup(group, records);
    lengths.add(raw.length);
    data.add(await (i == 1 ? slow(raw) : fast(raw)));
  }
  final header = ByteData(pageMapOffset + 2 * image.pages);
  void u32(int at, int value) => header.setUint32(at, value, Endian.little);
  u32(0, packedPageMagic);
  u32(8, groups.length);
  u32(12, image.bytes.length);
  u32(16, 2 * image.pages);
  u32(20, pageBytes);
  var cursor = 0;
  for (final (i, group) in groups.indexed) {
    final at = pageDirectoryOffset + pageGroupRecordBytes * i;
    u32(at, cursor);
    u32(at + 4, data[i].length);
    u32(at + 8, lengths[i] | (i == 1 ? 0 : 1 << 30));
    for (final page in group) {
      header.setUint16(pageMapOffset + page * 2, i, Endian.little);
    }
    cursor += data[i].length;
  }
  final output = BytesBuilder(copy: false)..add(header.buffer.asUint8List());
  for (final block in data) {
    output.add(block);
  }
  return output.takeBytes();
}

Uint8List recordPageGroup(List<int> group, List<List<Uint8List>> records) {
  final header = ByteData(4 + 2 * group.length + 24),
      lengths = BytesBuilder(copy: false);
  header.setUint32(0, group.length, Endian.little);
  final totals = List.filled(6, 0);
  for (final (i, page) in group.indexed) {
    header.setUint16(4 + 2 * i, page, Endian.little);
    for (final (column, part) in records[page].indexed) {
      writeUint(lengths, part.length);
      totals[column] += part.length;
    }
  }
  for (var i = 0; i < totals.length; i++) {
    header.setUint32(4 + 2 * group.length + 4 * i, totals[i], Endian.little);
  }
  final raw = BytesBuilder(copy: false)
    ..add(header.buffer.asUint8List())
    ..add(lengths.takeBytes());
  for (var i = 0; i < totals.length; i++) {
    for (final page in group) {
      raw.add(records[page][i]);
    }
  }
  return raw.takeBytes();
}
