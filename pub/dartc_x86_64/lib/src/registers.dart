part of '../dartc_x86_64.dart';

const _ax = X64Assembler.rax, _dx = X64Assembler.rdx;
const _sp = X64Assembler.rsp, _fp = X64Assembler.rbp;
const _tmp = X64Assembler.r10, _other = X64Assembler.r11;
const _xmm = 32, _floatRight = _xmm + 14, _floatTemp = _xmm + 15;
const _words = [
  X64Assembler.rdi,
  X64Assembler.rsi,
  _dx,
  X64Assembler.rcx,
  X64Assembler.r8,
  X64Assembler.r9,
];

/// The System V register subset. An indirect record result takes RDI.
bool fitsRegisters(int count, CallSignature signature) {
  final floats = signature.doubles.length;
  final result = signature.recordResult == 0 ? 0 : 1;
  return floats <= 8 && count - floats + result <= _words.length;
}

Iterable<(ValueId, int)> _arguments(
  List<ValueId> arguments,
  CallSignature signature,
) sync* {
  final indirect = signature.usesResultArea;
  var word = indirect ? 1 : 0, floating = _xmm;
  for (final (i, value) in arguments.indexed) {
    yield (
      value,
      indirect && i == arguments.length - 1
          ? _words.first
          : signature.doubles.contains(i)
          ? floating++
          : _words[word++],
    );
  }
}

int _result(CallSignature signature) => signature.returnsDouble ? _xmm : _ax;

const preservedWords = [X64Assembler.rbx, 12, 13, 14, 15];

RegisterFile _registers({bool isolated = false}) {
  final kept = isolated ? preservedWords.sublist(0, 4) : preservedWords;
  return RegisterFile(
    words: [_ax, ..._words, ...kept],
    division: (quotient: _ax, remainder: _dx),
    doubles: [for (var r = _xmm; r < _floatRight; r++) r],
    preserved: kept,
    preservedDoubles: const [],
    arguments: _arguments,
    result: _result,
    wordResults: const [_ax, _dx],
    floatingResults: const [_xmm, _xmm + 1],
    memoryArithmetic: true,
    destructiveFloat: true,
  );
}

final _ordinary = _registers(), _local = _registers(isolated: true);
