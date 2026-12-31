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

/// Whether something is done with what nobody catches.
bool _reports(List<Fragment> fragments) =>
    fragments.any((f) => f.symbol == _serviceSymbol(uncaughtObject));

/// What a throw in one of the [modules] needs to get out of it.
List<LirFunction> _throwServices(
  UnwindTable? table,
  FeatureSpace? modules,
  List<Fragment> fragments,
) => [
  if (table != null && modules != null)
    throwAcrossModules(
      table.anchor,
      modules,
      layout: table.layout,
      reports: _reports(fragments),
    ),
];

/// The entries of a throw that [code] names, which leaves it as [table] tells.
List<Fragment> _throwEntries(
  Target target,
  Iterable<Fragment> code,
  UnwindTable? table,
  Map<String, int> isolated,
) {
  if (table == null) return const [];
  final symbol = _serviceSymbol(throwOutward);
  final thrower = _serviceSymbol(throwObject);
  return [
    if (_enters(code, throwOutward))
      isaOf(target).throwOutward(symbol, thrower: thrower).before(thrower),
    isaOf(target).throwObject(
      thrower,
      search: _serviceSymbol(table.layout.search),
      // Only a register that some frame saves can differ where a handler is.
      saved: code.fold(0, (bits, f) => bits | (f.exit?.$1 ?? 0)),
      anchor: table.anchor,
      caught: isolated[caughtObject],
    ),
  ];
}
