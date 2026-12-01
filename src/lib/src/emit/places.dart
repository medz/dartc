import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import 'unsupported.dart';

/// Encodes where calls are in the source, for the runtime to search by where
/// they return to.
///
/// Each 4096-byte code page indexes its calls. A call packs its return
/// offset in the page above a 20-bit frame number. Frames share pairs of
/// function and file names. A directory gives the byte offset of each
/// 16-frame block and the end. The texts follow the blocks, each its byte
/// length and its UTF-8 bytes.
Uint8List encodePlaces(List<(int, LirPlace)> calls) {
  final records = _Frames(), numbers = Map<LirPlace, int>.identity();
  final known = <(int, int, int), int>{}, pairs = <(String, String), int>{};
  final texts = BytesBuilder(), textPlaces = <String, int>{};
  int text(String value) => textPlaces.putIfAbsent(value, () {
    final at = texts.length, bytes = utf8.encode(value);
    texts
      ..add(
        (ByteData(4)..setUint32(0, bytes.length, .little)).buffer.asUint8List(),
      )
      ..add(bytes);
    return at;
  });
  int number(LirPlace place) {
    if (numbers[place] case final found?) return found;
    final outer = place.outer == null ? 0 : number(place.outer!) + 1;
    if (place.line >= 1 << 20) {
      throw EmitUnsupported(placesSymbol, 'so many lines');
    }
    final pair = pairs.putIfAbsent((
      place.function,
      place.uri,
    ), () => pairs.length);
    return numbers[place] = known.putIfAbsent((pair, place.line, outer), () {
      final number = known.length;
      if (number >= 1 << 20) {
        throw EmitUnsupported(placesSymbol, 'so many places');
      }
      records.add(number, pair, place.line, outer);
      return number;
    });
  }

  final sorted = [...calls]..sort((a, b) => a.$1.compareTo(b.$1));
  final starts = <int>[], entries = <int>[];
  for (final (offset, place) in sorted) {
    while (starts.length <= offset >> 12) {
      starts.add(entries.length);
    }
    final at = number(place);
    entries.add((offset & 0xfff) << 20 | at);
  }
  starts.add(entries.length);
  final words = [
    starts.length - 1,
    ...starts,
    ...entries,
    pairs.length,
    for (final (function, file) in pairs.keys) ...[text(function), text(file)],
    records.blocks.length,
    ...records.blocks,
    records.bytes.length,
  ];
  final data = ByteData(words.length * 4);
  for (final (i, word) in words.indexed) {
    data.setUint32(i * 4, word & 0xffffffff, .little);
  }
  return (BytesBuilder()
        ..add(data.buffer.asUint8List())
        ..add(records.bytes)
        ..add(texts.takeBytes()))
      .takeBytes();
}

/// Within a block the name pair and line are signed deltas, starting at zero.
/// The low bits of the line's number tell if a pair delta follows and whether
/// the outer frame is absent, immediately previous, or farther back.
final class _Frames() {
  final blocks = <int>[], bytes = <int>[];
  int _pair = 0, _line = 0;

  void add(int index, int pair, int line, int outer) {
    if ((index & 15) == 0) {
      blocks.add(bytes.length);
      _pair = _line = 0;
    }
    final back = outer == 0 ? 0 : index + 1 - outer;
    final distance = back < 2 ? back : 2;
    _write((_signed(line - _line) << 3) | (pair == _pair ? 0 : 4) | distance);
    if (pair != _pair) _write(_signed(pair - _pair));
    if (back >= 2) _write(back - 2);
    _pair = pair;
    _line = line;
  }

  static int _signed(int n) => n >= 0 ? n << 1 : (-n << 1) - 1;

  void _write(int value) {
    while (value >= 128) {
      bytes.add(128 | (value & 127));
      value >>= 7;
    }
    bytes.add(value);
  }
}
