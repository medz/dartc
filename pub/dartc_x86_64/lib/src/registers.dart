part of '../dartc_x86_64.dart';

const _ax = X64Assembler.rax, _dx = X64Assembler.rdx;
const _sp = X64Assembler.rsp, _fp = X64Assembler.rbp;
const _tmp = X64Assembler.r10, _other = X64Assembler.r11;
const _isolate = 15;
const _xmm = 32;

/// How functions call each other and C.
enum X64Abi({
  /// What takes the arguments in words, in order.
  required final List<int> words,

  /// How many registers pass doubles, from the first on.
  required final int floats,

  /// The words that a function leaves as they were.
  required final List<int> preserved,

  /// The first of two scratch registers for doubles. Those from the second
  /// one on belong to the caller, if [_keepsFloats].
  required final int _scratch,
  required final int? _homeWords,
}) {
  systemV(
    words: [
      X64Assembler.rdi,
      X64Assembler.rsi,
      _dx,
      X64Assembler.rcx,
      X64Assembler.r8,
      X64Assembler.r9,
    ],
    floats: 8,
    preserved: [X64Assembler.rbx, 12, 13, 14, _isolate],
    scratch: 14,
    homeWords: null,
  ),

  /// Arguments take their registers by position, and the callee can store
  /// them in four words of the caller. All bits of XMM6 to XMM15 are kept.
  windows(
    words: [X64Assembler.rcx, _dx, X64Assembler.r8, X64Assembler.r9],
    floats: 4,
    preserved: [
      X64Assembler.rbx,
      X64Assembler.rsi,
      X64Assembler.rdi,
      12,
      13,
      14,
      _isolate,
    ],
    scratch: 4,
    homeWords: 4,
  );

  bool get _keepsFloats => this == windows;
  int get _floatRight => _xmm + _scratch;
  int get _floatTemp => _floatRight + 1;

  static const _vectors = 16;

  List<int> get _preservedDoubles => [
    if (_keepsFloats)
      for (var r = _floatTemp + 1; r < _xmm + _vectors; r++) r,
  ];

  List<int> get _bank => [
    for (final r in _preservedDoubles) ...[r, r],
    ...preserved,
  ];

  /// The words that a frame can save, in descending order in every frame. A
  /// vector has its high half first.
  int get bankWords => _bank.length;

  /// The frame of a function that is all of [text], if the system needs to
  /// know how the function entered it.
  List<CodeFrame> _framesOf(TextSection text, List<FrameStep> steps) =>
      this == windows && steps.isNotEmpty
      ? [CodeFrame(0, text.bytes.length, steps)]
      : const [];

  RegisterFile get registers => _files[(this, false)]!;

  RegisterFile _registers({required bool isolated}) {
    final kept = isolated
        ? preserved.sublist(0, preserved.length - 1)
        : preserved;
    final passing = [for (var i = 0; i < floats; i++) _xmm + i];
    return RegisterFile(
      words: [_ax, ...words, ...kept],
      division: (quotient: _ax, remainder: _dx),
      doubles: [
        for (var r = _xmm; r < _floatRight; r++) r,
        ..._preservedDoubles,
      ],
      preserved: kept,
      preservedDoubles: _preservedDoubles,
      bank: _bank,
      wordArguments: words,
      floatingArguments: passing,
      homeWords: _homeWords,
      resultArea: words.first,
      context: _ax,
      // More results than a C function has use other volatile registers.
      wordResults: switch (this) {
        systemV => const [
          _ax,
          _dx,
          X64Assembler.rcx,
          X64Assembler.rsi,
          X64Assembler.rdi,
          X64Assembler.r8,
          X64Assembler.r9,
        ],
        windows => const [
          _ax,
          _dx,
          X64Assembler.rcx,
          X64Assembler.r8,
          X64Assembler.r9,
        ],
      },
      floatingResults: passing,
      memoryArithmetic: true,
      exchange: (changes: 4, kept: {0, 1, 2}, inPlace: true),
      overwrites: true,
    );
  }
}

final _files = {
  for (final abi in X64Abi.values)
    for (final isolated in [false, true])
      (abi, isolated): abi._registers(isolated: isolated),
};
