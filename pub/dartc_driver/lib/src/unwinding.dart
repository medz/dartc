part of '../dartc_driver.dart';

bool _throws(Iterable<Fragment> fragments) =>
    _enters(fragments, throwObject) || _enters(fragments, throwOutward);

bool _enters(Iterable<Fragment> fragments, Declaration service) {
  final symbol = _serviceSymbol(service);
  return fragments.any((f) => f.relocations.any((r) => r.symbol == symbol));
}

/// Neighbours that leave their frames in the same way share a range.
UnwindTable _unwindTable(
  Target target,
  String anchor,
  Iterable<Fragment> fragments,
) {
  final exits = <FrameExit>{};
  var ranges = 0;
  FrameExit? last;
  for (final f in fragments) {
    if (f.exit case final exit? when exit != last) {
      exits.add(last = exit);
      ranges++;
    }
  }
  return UnwindTable(
    anchor,
    UnwindLayout(
      unit: target.architecture == .arm64 ? 2 : 1,
      ranges: ranges,
      exits: exits.length,
    ),
  );
}

LirFunction _unwinding(
  Target target,
  UnwindTable table,
  List<Fragment> fragments,
  _Split? split,
) {
  final report = _serviceSymbol(uncaughtObject);
  return handlerSearch(
    table.anchor,
    layout: table.layout,
    mark: isaOf(target).catchMark,
    reports: fragments.any((f) => f.symbol == report),
    features: split?.space,
  );
}

/// The entries of a throw that [code] names.
List<Fragment> _throwEntries(
  Target target,
  Iterable<Fragment> code,
  String anchor,
  Map<String, int> isolated,
) {
  final symbol = _serviceSymbol(throwOutward);
  final thrower = _serviceSymbol(throwObject);
  return [
    if (_enters(code, throwOutward))
      isaOf(target).throwOutward(symbol, thrower: thrower).before(thrower),
    if (_throws(code))
      _throwEntry(target, code, anchor, isolated[caughtObject]),
  ];
}

/// Only a register that some frame saves can differ where a handler is.
Fragment _throwEntry(
  Target target,
  Iterable<Fragment> code,
  String anchor,
  int? caught,
) {
  final saved = code.fold(0, (bits, f) => bits | (f.exit?.$1 ?? 0));
  final symbol = _serviceSymbol(throwObject);
  final search = _serviceSymbol(findHandler);
  return isaOf(target).throwObject(
    symbol,
    search: search,
    saved: saved,
    anchor: anchor,
    caught: caught,
  );
}
