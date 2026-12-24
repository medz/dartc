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
  var ranges = 0;
  FrameExit? last;
  for (final f in fragments) {
    if (f.exit case final exit? when exit != last) {
      last = exit;
      ranges++;
    }
  }
  return UnwindTable(
    anchor,
    UnwindLayout(unit: target.architecture == .arm64 ? 2 : 1, ranges: ranges),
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
    mark: switch (target.architecture) {
      .arm64 => arm64CatchMark,
      .x64 => x64.x64CatchMark,
    },
    reports: fragments.any((f) => f.symbol == report),
    features: split?.space,
  );
}

int _bankWords(Target target) => switch (target.architecture) {
  .arm64 => arm64BankWords,
  .x64 => x64AbiOf(target).bankWords,
};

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
      switch (target.architecture) {
        .arm64 => arm64ThrowOutward(symbol, thrower: thrower),
        .x64 => x64.x64ThrowOutward(symbol, thrower: thrower),
      }.before(thrower),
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
  final saved = code.fold(0, (bits, f) => bits | (f.exit?.saved ?? 0));
  final symbol = _serviceSymbol(throwObject);
  final search = _serviceSymbol(findHandler);
  return switch (target.architecture) {
    .arm64 => arm64Throw(
      symbol,
      search: search,
      saved: saved,
      anchor: anchor,
      caught: caught,
    ),
    .x64 => x64.x64Throw(
      symbol,
      search: search,
      saved: saved,
      anchor: anchor,
      caught: caught,
      abi: x64AbiOf(target),
    ),
  };
}
