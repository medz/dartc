part of '../dartc_x86_64.dart';

const _ax = X64Assembler.rax, _dx = X64Assembler.rdx;
const _sp = X64Assembler.rsp, _fp = X64Assembler.rbp;
const _tmp = X64Assembler.r10, _other = X64Assembler.r11;
const _isolate = 15;
const _xmm = 32, _floatRight = _xmm + 14, _floatTemp = _xmm + 15;
const _words = [
  X64Assembler.rdi,
  X64Assembler.rsi,
  _dx,
  X64Assembler.rcx,
  X64Assembler.r8,
  X64Assembler.r9,
];

const _floats = [
  _xmm,
  _xmm + 1,
  _xmm + 2,
  _xmm + 3,
  _xmm + 4,
  _xmm + 5,
  _xmm + 6,
  _xmm + 7,
];

const preservedWords = [X64Assembler.rbx, 12, 13, 14, _isolate];

RegisterFile _registers({bool isolated = false}) {
  final kept = isolated ? preservedWords.sublist(0, 4) : preservedWords;
  return RegisterFile(
    words: [_ax, ..._words, ...kept],
    division: (quotient: _ax, remainder: _dx),
    doubles: [for (var r = _xmm; r < _floatRight; r++) r],
    preserved: kept,
    preservedDoubles: const [],
    wordArguments: _words,
    floatingArguments: _floats,
    resultArea: _words.first,
    context: _ax,
    // More results than a C function has use other volatile registers.
    wordResults: const [
      _ax,
      _dx,
      X64Assembler.rcx,
      X64Assembler.rsi,
      X64Assembler.rdi,
      X64Assembler.r8,
      X64Assembler.r9,
    ],
    floatingResults: _floats,
    memoryArithmetic: true,
    destructiveFloat: true,
  );
}

final _ordinary = _registers(), _local = _registers(isolated: true);
