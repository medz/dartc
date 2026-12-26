import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

void main() {
  final text = utf8.encode(
    [
      for (var i = 0; i < 40000; i++)
        'line $i ${i * 7919 % 1000} of some text\n',
    ].join(),
  );
  final noise = Uint8List(300000);
  var state = 12345;
  for (var i = 0; i < noise.length; i++) {
    state = state * 1103515245 + 12345 & 0x7fffffff;
    noise[i] = state >> 16;
  }
  final archive = Archive()
    ..addFile(ArchiveFile.bytes('text.txt', text)..lastModTime = 0)
    ..addFile(ArchiveFile.bytes('noise.bin', noise)..lastModTime = 0);
  void show(String name, List<int> bytes) =>
      print('$name ${bytes.length} ${getCrc32(bytes)}');
  final tar = TarEncoder().encodeBytes(archive);
  show('tar', tar);
  for (final file in TarDecoder().decodeBytes(tar)) {
    show(file.name, file.content);
  }
  final gzip = GZipEncoderWeb().encodeBytes(tar);
  show('gzip', gzip.sublist(10));
  show('gunzip', GZipDecoderWeb().decodeBytes(gzip));
  final bzip = BZip2Encoder().encodeBytes(text);
  show('bzip2', bzip);
  show('bunzip2', BZip2Decoder().decodeBytes(bzip));
  final zip = ZipEncoder().encodeBytes(archive, modified: DateTime.utc(2020));
  for (final file in ZipDecoder().decodeBytes(zip)) {
    show(file.name, file.content);
  }
  final xz = XZEncoder().encodeBytes(text);
  show('xz', XZDecoder().decodeBytes(xz));
}
