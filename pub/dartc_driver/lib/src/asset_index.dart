part of '../dartc_driver.dart';

const _assetIndex = 'dartc.asset.index';
const _lastAsset = 'dartc.asset.last';
const _rowShift = 4;

/// The two offsets select the key and a record of flags, name and
/// diagnostic. Only emit the flags the loader needs. A failed open can
/// report the placement without keeping the search state across dlopen.
({Uint8List bytes, bool bundled, bool process}) _indexAssets(
  Map<String, CodeSupply> choices,
  String Function(String) bundled,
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

  final process = choices.values.any((s) => s is InProcess);
  final placed = choices.values.any((s) => s is LibraryFile);
  for (final (i, (entry, key)) in sorted.indexed) {
    final at = i << _rowShift;
    final supply = entry.value;
    rows.setUint64(at, append(key), .little);
    final name = _lookupName(supply, bundled);
    rows.setUint64(at + 8, rows.lengthInBytes + strings.length, .little);
    if (process) strings.addByte(name == null ? 0 : 1);
    if (placed) strings.addByte(supply is LibraryFile ? 1 : 0);
    append(utf8.encode(name ?? 'process'));
    append(utf8.encode(_loadMessage(entry.key, supply)));
  }
  final data = BytesBuilder(copy: false)
    ..add(rows.buffer.asUint8List())
    ..add(strings.takeBytes());
  return (bytes: data.takeBytes(), bundled: placed, process: process);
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
    final table = _indexAssets(choices, _bundled);
    index = table.bytes;
    final base = start.add(DataAddress(_assetIndex));
    final (found, row) = _search(f, start, missing, id, base, choices.length);
    final offset = found.add(LoadWord(row, .word, 8));
    final record = found.add(AddI64(base, offset));
    final size = (table.process ? 1 : 0) + (table.bundled ? 1 : 0);
    final name = size == 0 ? record : found.offset(record, size);
    void describe(WordBlock b, String end) {
      final n = b.add(CallDirect(_textLength, [name]));
      _write(b, b.offset(b.add(AddI64(name, n)), 1));
      _text(b, end);
    }

    final failed = f.block()..cold = true;
    final zero = start.number(0);
    failed.end = Return(zero);
    final path = table.process
        ? found.add(SelectI64(found.add(LoadWord(record, .byte)), name, zero))
        : name;
    return _load(
      f,
      found,
      failed,
      report,
      path,
      describe,
      display: name,
      bundleFlag: table.bundled
          ? (b) => b.add(LoadWord(record, .byte, size - 1))
          : null,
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
