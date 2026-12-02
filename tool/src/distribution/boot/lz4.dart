import 'memory.dart' as m;

/// Decodes one independent LZ4 block into its final virtual address.
/// Unaligned eight-byte copies are safe on all supported machines.
int lzDecode(int input, int end, int output, int limit, int scratch) {
  final start = output;
  while (input < end) {
    final token = m.load8(input++);
    var literals = token >>> 4;
    if (literals == 15) {
      int length;
      do {
        if (input >= end) return 0;
        length = m.load8(input++);
        literals += length;
      } while (length == 255);
    }
    if (literals > end - input || literals > limit - output) return 0;
    while (literals >= 8) {
      m.store64(output, m.load64(input));
      input += 8;
      output += 8;
      literals -= 8;
    }
    while (literals-- > 0) {
      m.store8(output++, m.load8(input++));
    }
    if (input == end) return output == limit ? 1 : 0;
    if (end - input < 2) return 0;
    final offset = m.load8(input) | (m.load8(input + 1) << 8);
    input += 2;
    if (offset == 0 || offset > output - start) return 0;
    var match = (token & 15) + 4;
    if (match == 19) {
      int length;
      do {
        if (input >= end) return 0;
        length = m.load8(input++);
        match += length;
      } while (length == 255);
    }
    if (match > limit - output) return 0;
    if (offset >= 8) {
      while (match >= 8) {
        m.store64(output, m.load64(output - offset));
        output += 8;
        match -= 8;
      }
    }
    while (match-- > 0) {
      m.store8(output, m.load8(output - offset));
      output++;
    }
  }
  return 0;
}
