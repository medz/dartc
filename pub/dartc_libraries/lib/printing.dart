/// Where `print` sends its lines, and what the trace of an error has to ask.
library;

import 'package:dartc_libraries/primitives.dart';

/// Writes a line. A zone that handles printing puts its own function here, so
/// that a program without one holds no zones.
void Function(String line) printLine = writeLine;

/// Set while an `async` body goes on after a wait, in a program whose traces tell
/// lines. It gives for each body that waits for this one where that goes on and
/// the line at which it stopped.
List<int> Function()? waitingBodies;

/// Text with a unit for each byte of [text] in UTF-8. That is [text] itself if
/// it is ASCII. A surrogate without its other half becomes U+FFFD.
///
/// The compiler puts this before each line that it writes.
String printable(String text) {
  final units = text.length, narrow = isNarrow(text);
  if (narrow) {
    var at = 0;
    // The word at the end has zeros after the text.
    while (at < units && textWordAt(text, at) & 0x8080808080808080 == 0) {
      at += 8;
    }
    if (at >= units) return text;
  }
  // A unit takes three bytes at most.
  final bytes = NarrowText(3 * units);
  var at = 0;
  for (var i = 0; i < units; i++) {
    var unit = narrow ? narrowUnitAt(text, i) : wideUnitAt(text, i);
    var shift = 0, lead = 0;
    if (unit >= 0x80) {
      shift = 6;
      lead = 0xc0;
    }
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
