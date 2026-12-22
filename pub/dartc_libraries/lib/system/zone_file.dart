part of 'system.dart';

/// The changes of local time that a TZif file lists, as RFC 9636 describes it.
final class ZoneFile._(
  final Bytes _bytes, {

  /// Where the times of the changes start, each a big-endian word.
  required final int _times,
  required final int _count,

  /// Where the names of the types start.
  required final int _names,

  /// What holds after the last change.
  required final TimeZone? _rest,
}) implements TimeZone {
  /// Reads the first [length] bytes. Gives null if they are no such file.
  static TimeZone? parse(Bytes bytes, int length) {
    const header = 44;
    if (length < header || bytes.getInt32(0) != _magic) return null;
    // Files since version 2 repeat all with times of 64 bits.
    if (bytes.getUint8(4) == 0) return null;
    final [utc, standard, leaps, times, types, names] = _counts(bytes, 0);
    final start =
        header + times * 5 + types * 6 + names + leaps * 8 + standard + utc;
    if (length < start + header || bytes.getInt32(start) != _magic) return null;
    final [utc2, standard2, leaps2, times2, types2, names2] = _counts(
      bytes,
      start,
    );
    final body = start + header;
    final end =
        body +
        times2 * 9 +
        types2 * 6 +
        names2 +
        leaps2 * 12 +
        standard2 +
        utc2;
    if (types2 == 0 || length < end + 2) return null;
    return ZoneFile._(
      bytes,
      times: body,
      count: times2,
      names: body + times2 * 9 + types2 * 6,
      rest: ZoneRule.parse(textOf(bytes, end + 1, length - 1)),
    );
  }

  /// `TZif` as a word of the machine.
  static const _magic = 0x66695a54;

  static List<int> _counts(Bytes bytes, int header) => [
    for (var i = 0; i < 6; i++) _word(bytes, header + 20 + 4 * i),
  ];

  /// The big-endian word of 32 bits at [at].
  static int _word(Bytes bytes, int at) {
    final high = bytes.getInt8(at) << 24 | bytes.getUint8(at + 1) << 16;
    return high | bytes.getUint8(at + 2) << 8 | bytes.getUint8(at + 3);
  }

  int _time(int index) =>
      _word(_bytes, _times + 8 * index) << 32 |
      _word(_bytes, _times + 8 * index + 4) & 0xffffffff;

  @override
  int offsetAt(int time) => switch (_typeAt(time)) {
    null => _rest!.offsetAt(time),
    final type => _word(_bytes, type),
  };

  @override
  String nameAt(int time) {
    final type = _typeAt(time);
    if (type == null) return _rest!.nameAt(time);
    final start = _names + _bytes.getUint8(type + 5);
    var end = start;
    while (_bytes.getUint8(end) != 0) {
      end++;
    }
    return textOf(_bytes, start, end);
  }

  /// Where the type of [time] starts, or null if [_rest] tells it.
  int? _typeAt(int time) {
    // How many changes came before.
    var low = 0;
    var high = _count;
    while (low < high) {
      final middle = (low + high) >> 1;
      _time(middle) <= time ? low = middle + 1 : high = middle;
    }
    if (low == _count && _rest != null) return null;
    // The first type holds before all changes.
    final type = low == 0 ? 0 : _bytes.getUint8(_times + 8 * _count + low - 1);
    return _times + 9 * _count + 6 * type;
  }
}
