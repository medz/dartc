// The sizes of cells: the multiples of 16 up to [smallCell], then four up to
// each power of two, up to [largestCell]. Larger objects have a block each.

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
  var shift = 7, first = smallCell ~/ 16;
  while (cell >> shift > 8) {
    shift++;
    first += 4;
  }
  return first + (cell >> shift) - 4;
}
