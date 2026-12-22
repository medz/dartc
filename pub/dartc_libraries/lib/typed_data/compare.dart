part of 'typed_data.dart';

/// Whether the elements of [list] from [start] to [end] have the same bytes as
/// those of [other] from [otherStart]. Integers are equal exactly then.
bool _equalRanges(_View list, int start, int end, _View other, int otherStart) {
  RangeError.checkValidRange(start, end, list._length);
  RangeError.checkValidRange(
    otherStart,
    otherStart + end - start,
    other._length,
  );
  final size = list.elementSizeInBytes;
  final a = list._bytes;
  final b = other._bytes;
  final atA = list.offsetInBytes + start * size;
  final atB = other.offsetInBytes + otherStart * size;
  final bytes = (end - start) * size;
  var i = 0;
  for (; i + 8 <= bytes; i += 8) {
    if (a.getInt64(atA + i) != b.getInt64(atB + i)) return false;
  }
  for (; i < bytes; i++) {
    if (a.getUint8(atA + i) != b.getUint8(atB + i)) return false;
  }
  return true;
}

extension Uint8ListComparison on Uint8List {
  bool rangeEquals(int start, int end, Uint8List other, [int otherStart = 0]) =>
      _equalRanges(this as _View, start, end, other as _View, otherStart);
}

extension Int8ListComparison on Int8List {
  bool rangeEquals(int start, int end, Int8List other, [int otherStart = 0]) =>
      _equalRanges(this as _View, start, end, other as _View, otherStart);
}

extension Uint8ClampedListComparison on Uint8ClampedList {
  bool rangeEquals(
    int start,
    int end,
    Uint8ClampedList other, [
    int otherStart = 0,
  ]) => _equalRanges(this as _View, start, end, other as _View, otherStart);
}

extension Uint16ListComparison on Uint16List {
  bool rangeEquals(
    int start,
    int end,
    Uint16List other, [
    int otherStart = 0,
  ]) => _equalRanges(this as _View, start, end, other as _View, otherStart);
}

extension Int16ListComparison on Int16List {
  bool rangeEquals(int start, int end, Int16List other, [int otherStart = 0]) =>
      _equalRanges(this as _View, start, end, other as _View, otherStart);
}

extension Uint32ListComparison on Uint32List {
  bool rangeEquals(
    int start,
    int end,
    Uint32List other, [
    int otherStart = 0,
  ]) => _equalRanges(this as _View, start, end, other as _View, otherStart);
}

extension Int32ListComparison on Int32List {
  bool rangeEquals(int start, int end, Int32List other, [int otherStart = 0]) =>
      _equalRanges(this as _View, start, end, other as _View, otherStart);
}

extension Uint64ListComparison on Uint64List {
  bool rangeEquals(
    int start,
    int end,
    Uint64List other, [
    int otherStart = 0,
  ]) => _equalRanges(this as _View, start, end, other as _View, otherStart);
}

extension Int64ListComparison on Int64List {
  bool rangeEquals(int start, int end, Int64List other, [int otherStart = 0]) =>
      _equalRanges(this as _View, start, end, other as _View, otherStart);
}

extension ByteDataComparison on ByteData {
  bool rangeEquals(int start, int end, ByteData other, [int otherStart = 0]) =>
      _equalRanges(this as _View, start, end, other as _View, otherStart);
}
