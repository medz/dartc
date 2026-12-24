part of 'system.dart';

// What this isolate has open, so that it can close that when it ends. The table
// is no object, since an exhausted stack leaves those in any state. Each file is
// in the place that its number leads to or in the next free one. A free place
// has zero, and any other the complement of the number, as that can be zero too.
// Nothing here calls anything between two writes, so the stack never ends there.
var _openTable = 0;
var _openPlaces = 0;
var _openCount = 0;

/// Lets [file] end with this isolate, unless it is an error. A program without
/// other isolates needs no table.
int _own(int file) {
  if (currentIsolate() == 0 || file < 0) return file;
  if (2 * _openCount >= _openPlaces) _growOpenTable();
  store64(_openPlaceOf(file), ~file);
  _openCount++;
  return file;
}

void _growOpenTable() {
  final table = _openTable, end = table + 8 * _openPlaces;
  final places = max(2 * _openPlaces, 512);
  final grown = mapMemory(8 * places);
  _openTable = grown;
  _openPlaces = places;
  for (var at = table; at < end; at += 8) {
    final entry = loadInt64(at);
    if (entry != 0) store64(_openPlaceOf(~entry), entry);
  }
  if (table != 0) unmapMemory(table, end - table);
}

/// Where [file] is, or the free place where it belongs.
int _openPlaceOf(int file) {
  final mask = 8 * _openPlaces - 1;
  var offset = 8 * file & mask;
  while (true) {
    final entry = loadInt64(_openTable + offset);
    if (entry == 0 || entry == ~file) return _openTable + offset;
    offset = offset + 8 & mask;
  }
}

/// Forgets [file], which may be one that no isolate owns.
void _disown(int file) {
  if (currentIsolate() == 0 || _openCount == 0) return;
  final table = _openTable, mask = 8 * _openPlaces - 1;
  var free = _openPlaceOf(file) - table;
  if (loadInt64(table + free) == 0) return;
  // A later file moves up if the search for it would end at the free place.
  for (var at = free + 8 & mask; ; at = at + 8 & mask) {
    final entry = loadInt64(table + at);
    if (entry == 0) break;
    if ((at - 8 * ~entry & mask) < (at - free & mask)) continue;
    store64(table + free, entry);
    free = at;
  }
  store64(table + free, 0);
  _openCount--;
}

/// Closes what this isolate has open when it ends. That makes no object and
/// uses none, so it also serves one whose stack is exhausted.
void closeOpenFiles() {
  closeSignals();
  if (_openCount == 0) return;
  final table = _openTable, end = table + 8 * _openPlaces;
  for (var at = table; at < end; at += 8) {
    final entry = loadInt64(at);
    if (entry == 0) continue;
    store64(at, 0);
    _release(~entry);
  }
  _openCount = 0;
  _openPlaces = 0;
  unmapMemory(table, end - table);
}
