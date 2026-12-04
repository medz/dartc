// The sizes of cells: the multiples of 16 up to [smallCell], then four up to
// each power of two, up to [largestCell]. Larger objects have a block each.

import 'machine.dart';

/// Writes [value] into each word of [bytes] at [address], two at a time.
///
/// It writes no word that does not begin within them.
void fillWords(int address, int bytes, int value) {
  final end = address + bytes;
  var at = address;
  for (; at < end - 8; at += 16) {
    store64(at, value);
    store64(at + 8, value);
  }
  if (at < end) store64(at, value);
}

/// The largest cells that allocation takes from a list without a call.
const smallCell = 512;

/// The largest cells that share blocks.
const largestCell = 32768;

/// The size of the cell that [bytes] need, which are a multiple of 16.
int cellFor(int bytes) {
  if (bytes <= smallCell || bytes > largestCell) return bytes;
  var step = smallCell ~/ 4;
  while (bytes > step * 8) {
    step *= 2;
  }
  return (bytes + step - 1) & -step;
}

/// Which of the sizes [cell] is. The large ones are one.
int sizeOf(int cell) {
  if (cell <= smallCell) return cell >> 4;
  if (cell > largestCell) return 0;
  var rest = cell >> 7, first = smallCell ~/ 16;
  while (rest > 8) {
    rest >>= 1;
    first += 4;
  }
  return first + rest - 4;
}
