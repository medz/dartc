/// Where `print` sends its lines.
library;

import 'package:dartc_libraries/primitives.dart';

/// Writes a line. A zone that handles printing puts its own function here, so
/// that a program without one holds no zones.
void Function(String line) printLine = writeLine;

/// Text with a unit for each byte of [text] in UTF-8. That is [text] itself if
/// it is ASCII. A surrogate without its other half becomes U+FFFD.
///
/// The compiler puts this before each line that it writes.
String printable(String text) {
  final units = text.length;
  var at = 0;
  if (isNarrow(text)) {
    while (at + 8 <= units && textWordAt(text, at) & 0x8080808080808080 == 0) {
      at += 8;
    }
    while (at < units && narrowUnitAt(text, at) < 0x80) {
      at++;
    }
    if (at == units) return text;
  }
  return _encoded(text, units);
}

/// Has room for the three bytes that a unit takes at most.
String _encoded(String text, int units) {
  final bytes = NarrowText(3 * units);
  final narrow = isNarrow(text);
  var at = 0;
  for (var i = 0; i < units; i++) {
    var unit = narrow ? narrowUnitAt(text, i) : wideUnitAt(text, i);
    if (unit < 0x80) {
      bytes[at++] = unit;
      continue;
    }
    var shift = 6;
    var lead = 0xc0;
    if (unit >= 0x800) {
      shift = 12;
      lead = 0xe0;
      if (unit & 0xf800 == 0xd800) {
        final next = i + 1 < units ? wideUnitAt(text, i + 1) : 0;
        if (unit < 0xdc00 && next & 0xfc00 == 0xdc00) {
          unit = (unit << 10) + next - 0x35fdc00;
          shift = 18;
          lead = 0xf0;
          i++;
        } else {
          unit = 0xfffd;
        }
      }
    }
    bytes[at++] = lead | unit >>> shift;
    while (shift > 0) {
      shift -= 6;
      bytes[at++] = 0x80 | unit >>> shift & 0x3f;
    }
  }
  return (NarrowText(at)..copy(0, bytes, 0, at)).finish();
}
