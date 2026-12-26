part of '../dartc_x86_64.dart';

/// x86-64 under the calling convention [abi].
final class X64Isa(final X64Abi abi) implements Isa {
  @override
  int get instructionBytes => 1;

  @override
  RegisterFile get registers => abi.registers;

  /// SSE2 has only the order of narrow numbers with a sign.
  @override
  ({bool words, bool unsigned}) get laneOrders =>
      (words: false, unsigned: false);

  @override
  int get bankWords => abi.bankWords;

  @override
  CatchMark get catchMark => x64CatchMark;

  @override
  Map<String, int> get storage => const {fusedState: 4, cipherState: 4};

  @override
  Fragment compile(
    LirFunction function,
    String symbol,
    String Function(Declaration) symbolOf, {
    Map<String, int> isolated = const {},
    bool hostLinked = false,
    bool frameRoots = false,
  }) => compileFunction(
    function,
    symbol,
    symbolOf,
    isolated: isolated,
    frameRoots: frameRoots,
    abi: abi,
  );

  /// Where products are faster on some processors only, a function has two
  /// bodies, between which each call chooses.
  @override
  List<Fragment> compileChoices(
    LirFunction function,
    String symbol,
    String Function(Declaration) symbolOf, {
    Map<String, int> isolated = const {},
    bool hostLinked = false,
    bool frameRoots = false,
  }) {
    Fragment body(String symbol, {bool fused = false}) => compileFunction(
      function,
      symbol,
      symbolOf,
      isolated: isolated,
      frameRoots: frameRoots,
      fused: fused,
      abi: abi,
    );
    if (!usesProducts(function)) return [body(symbol)];
    final fused = '$symbol.fused', separate = '$symbol.separate';
    return [
      chooseProducts(symbol, fused: fused, separate: separate),
      body(fused, fused: true),
      body(separate),
    ];
  }

  @override
  void pack(List<Fragment> functions) => packX64Functions(functions);

  @override
  Fragment throwObject(
    String symbol, {
    required String search,
    required int saved,
    required String anchor,
    required int? caught,
  }) => x64Throw(
    symbol,
    search: search,
    saved: saved,
    anchor: anchor,
    caught: caught,
    abi: abi,
  );

  @override
  Fragment throwOutward(String symbol, {required String thrower}) =>
      x64ThrowOutward(symbol, thrower: thrower);

  @override
  Fragment trampolines(String symbol) => x64Trampolines(symbol);

  @override
  Fragment enterC(
    String symbol, {
    required int? suspended,
    required bool leaves,
  }) => x64EnterC(symbol, suspended: suspended, leaves: leaves, abi: abi);

  @override
  Fragment returnFromC(String symbol, {required int? suspended}) =>
      x64ReturnFromC(symbol, suspended: suspended, abi: abi);

  @override
  Fragment? compareExchange(String symbol) => null;

  static const _ciphers = 'dartc:processor.cipherInstructions';
  static Fragment _probeCiphers() => cipherProbe(_ciphers);

  @override
  Map<String, Fragment Function()> get services => const {
    fusedProbeSymbol: fusedProbe,
    _ciphers: _probeCiphers,
  };

  @override
  Uint8List? constant(String symbol) => doubleConstant(symbol);
}
