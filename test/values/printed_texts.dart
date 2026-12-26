/// What `print` writes for texts of each width, whose units it finds in words
/// of eight, and for surrogates with and without their other half.
void main() {
  final ends = [
    [0x7f],
    [0x80],
    [0xff],
    [0x7ff],
    [0x800],
    [0xffff],
    [0xd83d, 0xde00],
    [0xdbff, 0xdfff],
    [0xd800],
    [0xdc00],
    [0xd800, 0x41],
    [0xd800, 0xd800, 0xdc00],
    [0xdc00, 0xd800],
  ];
  for (var length = 0; length < 18; length++) {
    print(String.fromCharCodes(List.filled(length, 0x61)));
    for (final end in length < 7 || length > 9 ? [ends[length % 13]] : ends) {
      final before = List.filled(length, 0x62);
      print(String.fromCharCodes([...before, ...end]));
      print(String.fromCharCodes([...end, ...before, 0x63]));
    }
  }
}
