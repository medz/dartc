import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';

import 'unsupported.dart';

/// Encodes where calls are in the source, for the runtime to search by where
/// they return to.
///
/// Each 4096-byte page indexes runs of at most 16 calls. The first call
/// stores its offset and frame; the rest store their deltas. Frames share pairs of
/// function and file names. A directory gives the byte offset of each
/// 16-frame block and the end. The texts follow the blocks, each its byte
/// length and its UTF-8 bytes.
Uint8List encodePlaces(
  List<(int, LirPlace)> calls, [
  Iterable<LirPlace> cold = const [],
]) {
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

  var ordinal = 0;
  for (final place in cold) {
    if (number(place) != ordinal++) {
      throw StateError(
        'Cold frames must be unique and follow their inline parent.',
      );
    }
  }
  final index = _indexCalls(calls, number);
  final words = [
    pairs.length,
    for (final (function, file) in pairs.keys) ...[text(function), text(file)],
    records.blocks.length,
    ...records.blocks,
    records.bytes.length,
  ];
  return (index
        ..add(_words(words))
        ..add(records.bytes)
        ..add(texts.takeBytes()))
      .takeBytes();
}

BytesBuilder _indexCalls(
  List<(int, LirPlace)> calls,
  int Function(LirPlace) number,
) {
  final starts = <int>[], runs = <int>[], bytes = <int>[];
  var count = 0, lastPc = 0, lastFrame = 0;
  final sorted = [...calls]..sort((a, b) => a.$1.compareTo(b.$1));
  for (final (pc, place) in sorted) {
    while (starts.length <= pc >> 12) {
      starts.add(runs.length ~/ 2);
      count = 0;
    }
    final frame = number(place);
    if ((count++ & 15) == 0) {
      runs.add((pc & 0xfff) << 20 | frame);
      runs.add(bytes.length);
    } else {
      final delta = frame - lastFrame;
      final mode = switch (delta) {
        1 => 0,
        0 => 1,
        -1 => 2,
        _ => 3,
      };
      _write(bytes, ((pc - lastPc) << 2) | mode);
      if (mode == 3) _write(bytes, _signed(delta));
    }
    lastPc = pc;
    lastFrame = frame;
  }
  return BytesBuilder(copy: false)
    ..add(
      _words([
        starts.length,
        ...starts,
        runs.length ~/ 2,
        ...runs,
        0,
        bytes.length,
      ]),
    )
    ..add(Uint8List((bytes.length + 3) & ~3)..setAll(0, bytes));
}

Uint8List _words(List<int> words) {
  final data = ByteData(words.length * 4);
  for (final (i, word) in words.indexed) {
    data.setUint32(i * 4, word & 0xffffffff, .little);
  }
  return data.buffer.asUint8List();
}

int _signed(int n) => n >= 0 ? n << 1 : (-n << 1) - 1;

void _write(List<int> bytes, int value) {
  while (value >= 128) {
    bytes.add(128 | (value & 127));
    value >>= 7;
  }
  bytes.add(value);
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
    _write(
      bytes,
      (_signed(line - _line) << 3) | (pair == _pair ? 0 : 4) | distance,
    );
    if (pair != _pair) _write(bytes, _signed(pair - _pair));
    if (back >= 2) _write(bytes, back - 2);
    _pair = pair;
    _line = line;
  }
}
