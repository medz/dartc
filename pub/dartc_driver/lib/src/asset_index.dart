part of '../dartc_driver.dart';

const _assetIndex = 'dartc.asset.index';
const _assetPaths = 'dartc.asset.paths';
const _lastAsset = 'dartc.asset.last';
const _rowShift = 5;

/// Four words per row. The key, description and non-process name point
/// into the following byte strings by offset, with no loader relocations.
/// The last word identifies a bundled file. On Linux it also locates
/// the writable path slot, numbered from one.
({Uint8List bytes, int pathBytes, bool process}) _indexAssets(
  Map<String, CodeSupply> choices,
  String root,
) {
  final sorted = [
    for (final entry in choices.entries) (entry, utf8.encode(entry.key)),
  ]..sort((a, b) => _compareBytes(a.$2, b.$2));
  final rows = ByteData(sorted.length << _rowShift);
  final strings = BytesBuilder(copy: false);
  int append(List<int> bytes) {
    final offset = rows.lengthInBytes + strings.length;
    strings
      ..add(bytes)
      ..addByte(0);
    return offset;
  }

  final slots = <String, int>{};
  var process = false;
  for (final (i, (entry, key)) in sorted.indexed) {
    final at = i << _rowShift;
    final supply = entry.value;
    rows.setUint64(at, append(key), .little);
    final message = _loadMessage(entry.key, supply);
    rows.setUint64(at + 8, append(utf8.encode(message)), .little);
    switch (supply) {
      case LibraryFile(:final name):
        final slot = slots.putIfAbsent(name, () => 8 * (slots.length + 1));
        rows.setUint64(
          at + 16,
          append(utf8.encode('${root}lib/$name')),
          .little,
        );
        rows.setUint64(at + 24, slot, .little);
      case SystemLibrary(:final name):
        rows.setUint64(at + 16, append(utf8.encode(name)), .little);
      case InProcess():
        process = true;
    }
  }
  final data = BytesBuilder(copy: false)
    ..add(rows.buffer.asUint8List())
    ..add(strings.takeBytes());
  return (
    bytes: data.takeBytes(),
    pathBytes: 8 * slots.length,
    process: process,
  );
}

/// strcmp orders unsigned bytes. UTF-16 ordering would disagree for some
/// pairs of supplementary and basic multilingual plane characters.
int _compareBytes(List<int> a, List<int> b) {
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i] - b[i];
  }
  return a.length - b.length;
}

extension on _AssetLoader {
  /// Only an ID known at run time needs selection. The empty and
  /// singleton cases have no search interval or table.
  LirFunction select(
    Declaration d,
    Map<String, CodeSupply> choices,
    Declaration Function(String) open,
  ) {
    final f = WordBuilder(d), start = f.block(2);
    final [id, report] = start.parameters;
    if (choices.isEmpty) {
      _missing(f, start, report, id);
      return f.finish();
    }
    final missing = f.block()..cold = true;
    _missing(f, missing, report, id);
    if (choices.length == 1) {
      final key = choices.keys.single;
      final cmp = start.add(CallDirect(_compareId, [id, _name(start, key)]));
      final match = f.block();
      start.end = Branch(
        start.add(ZeroExtendI32(cmp)),
        missing.edge(),
        match.edge(),
      );
      match.end = Return(match.add(CallDirect(open(key), [report])));
      return f.finish();
    }
    final table = _indexAssets(choices, _root);
    index = table.bytes;
    final base = start.add(DataAddress(_assetIndex));
    final (found, row) = _search(f, start, missing, id, base, choices.length);
    ValueId word(WordBlock b, int at) =>
        b.add(LoadWord(b.offset(row, at), .word));
    void describe(WordBlock b, String end) {
      _write(b, b.add(AddI64(base, word(b, 8))));
      _text(b, end);
    }

    final failed = f.block()..cold = true;
    final zero = start.number(0);
    failed.end = Return(zero);
    final offset = word(found, 16);
    final name = found.add(AddI64(base, offset));
    final path = table.process
        ? found.add(SelectI64(offset, name, zero))
        : name;
    if (table.pathBytes == 0 || macos) {
      return _load(
        f,
        found,
        failed,
        report,
        path,
        describe,
        bundleFlag: table.pathBytes == 0 ? null : word(found, 24),
        mayBeProcess: table.process,
      );
    }
    storage[_assetPaths] = table.pathBytes;
    final file = f.block();
    final slot = word(found, 24);
    final paths = file.add(DataAddress(_assetPaths));
    final location = file.offset(file.add(AddI64(paths, slot)), -8);
    final load = _bundled(f, file, failed, report, location, describe, (b) {
      final length = b.add(CallDirect(_textLength, [name]));
      return (name, b.offset(length, 1));
    });
    found.end = Branch(slot, file.edge(), load.edge([path]));
    return _load(
      f,
      load,
      failed,
      report,
      load.parameters.single,
      describe,
      mayBeProcess: table.process,
    );
  }

  /// A mismatch excludes the midpoint and one side. No bytes from an
  /// empty interval are read, even if the requested key sorts last.
  (WordBlock, ValueId) _search(
    WordBuilder f,
    WordBlock start,
    WordBlock missing,
    ValueId id,
    ValueId base,
    int length,
  ) {
    // Try the last match first. A zero-initialized displacement starts
    // at the middle. Only equal keys update it. Always compare the bytes
    // again and acquire a separate loader reference after a hit.
    final middle = length ~/ 2;
    storage[_lastAsset] = 8;
    final slot = start.add(DataAddress(_lastAsset));
    final first = start.offset(start.add(LoadWord(slot, .word)), middle);
    final zero = start.number(0);
    final compare = f.block(3), narrow = f.block(), found = f.block();
    start.end = Jump(compare.edge([zero, start.number(length), first]));
    final [lo, hi, mid] = compare.parameters;
    final offset = compare.add(ShiftLeftI64(mid, compare.number(_rowShift)));
    final row = compare.add(AddI64(base, offset));
    final key = compare.add(AddI64(base, compare.add(LoadWord(row, .word))));
    final result = compare.add(CallDirect(_compareId, [id, key]));
    final delta = compare.add(SignExtendI32(result));
    compare.end = Branch(delta, narrow.edge(), found.edge());
    final less = narrow.add(SignedLessI64(delta, zero));
    final lower = narrow.add(SelectI64(less, lo, narrow.offset(mid, 1)));
    final upper = narrow.add(SelectI64(less, mid, hi));
    final width = narrow.add(SubI64(upper, lower));
    final half = narrow.add(ShiftRightI64(width, 1));
    final next = narrow.add(AddI64(lower, half));
    narrow.end = Branch(
      width,
      compare.edge([lower, upper, next]),
      missing.edge(),
    );
    found.add(StoreWord(slot, found.offset(mid, -middle), .word));
    return (found, row);
  }
}
