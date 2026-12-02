import 'dart:convert';
import 'dart:typed_data';

/// The file range and load address of a section emitted by dartc.
typedef ImageSection = ({int offset, int size, int address});

/// Reads the release linker's section positions for the installation recipe.
Map<String, ImageSection> imageSections(Uint8List image) {
  final data = ByteData.sublistView(image);
  int word(int at) => data.getUint32(at, .little);
  int wide(int at) => data.getUint64(at, .little);
  String name(int at, int end) {
    var i = at;
    while (i < end && image[i] != 0) {
      i++;
    }
    return ascii.decode(Uint8List.sublistView(image, at, i));
  }

  final result = <String, ImageSection>{};
  if (word(0) == 0xfeedfacf) {
    var command = 32;
    final count = word(16);
    for (var i = 0; i < count; i++) {
      if (word(command) == 0x19) {
        final sections = word(command + 64);
        for (var j = 0; j < sections; j++) {
          final at = command + 72 + 80 * j;
          final segment = name(at + 16, at + 32);
          result['$segment,${name(at, at + 16)}'] = (
            offset: word(at + 48),
            size: wide(at + 40),
            address: wide(at + 32),
          );
        }
      }
      command += word(command + 4);
    }
  } else {
    final table = wide(40), width = data.getUint16(58, .little);
    final length = data.getUint16(60, .little);
    final strings = wide(table + width * data.getUint16(62, .little) + 24);
    for (var i = 0; i < length; i++) {
      final at = table + i * width;
      result[name(strings + word(at), image.length)] = (
        offset: wide(at + 24),
        size: wide(at + 32),
        address: wide(at + 16),
      );
    }
  }
  return result;
}
