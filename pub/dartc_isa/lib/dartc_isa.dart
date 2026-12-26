/// What the assemblers of all instruction sets have in common.
library;

import 'dart:typed_data';

import 'package:dartc_ir/lir.dart' show LirFunction;
import 'package:dartc_ir/ssa.dart' show CatchMark, Declaration;
import 'package:dartc_object/dartc_object.dart';

import 'allocation.dart' show RegisterFile;

/// A position in one instruction stream, bound once, in bytes.
final class CodeLabel() {
  late final int _offset;
  int get offset => _offset;
}

/// The finished section and, if any instructions grew, the map from the
/// original byte positions of return addresses and other metadata.
final class Assembly(
  final TextSection text, {
  final int Function(int)? finalOffset,
});

/// A stream of selected instructions with physical register operands.
/// Targets expose their own arithmetic, conditions and addressing modes.
abstract base class Assembler() {
  int get offset;
  final safepoints = <Safepoint>[];

  void bind(CodeLabel label) => label._offset = offset;

  void jump(CodeLabel label);
  void breakpoint();
  void constant(int register, int value);

  /// Resolves local labels and publishes symbol and relocation positions
  /// in the same layout. [symbols] uses the offsets recorded during emission.
  Assembly finish([Map<String, int> symbols = const {}]);
}

/// Which places hold the same word in straight code, so that nothing copies it
/// again. A place is the number of a register or, below zero, a word of the
/// frame that no address names. All is forgotten after an instruction that
/// nothing here is told of, which positions in the code show.
final class Copies() {
  final _pairs = <(int, int)>[];
  int _end = -1;

  void forget() => _end = -1;

  bool areSame(int now, int a, int b) =>
      _end == now && (_pairs.contains((a, b)) || _pairs.contains((b, a)));

  /// A register that has the word at [place].
  int? registerWith(int now, int place) {
    if (_end != now) return null;
    for (final (a, b) in _pairs) {
      if (a == place && b >= 0) return b;
      if (b == place && a >= 0) return a;
    }
    return null;
  }

  /// The instruction from [before] to [now] copied the word at [from] to [to].
  void copied(int before, int now, int to, int from) {
    if (_end != before) _pairs.clear();
    wrote(_end = before, now, to);
    _pairs.addAll([
      for (final (a, b) in _pairs)
        if (a == from || b == from) (to, a == from ? b : a),
      (to, from),
    ]);
  }

  /// The instruction from [before] to [now] wrote only [place], if any.
  void wrote(int before, int now, [int? place]) {
    if (_end != before) return;
    if (place != null) {
      _pairs.removeWhere((p) => p.$1 == place || p.$2 == place);
    }
    _end = now;
  }
}

/// Mutable text during emission and branch relaxation. Bytes and A64
/// words occupy their actual width. Offsets stay valid as the code grows.
final class CodePages() {
  static const _shift = 14, _size = 1 << _shift, _mask = _size - 1;
  final _chunks = <(Uint8List, ByteData)>[];
  int _next = 0;
  int get length => _next;
  late Uint8List _tail;
  late ByteData _data;

  void _grow() {
    _tail = Uint8List(_size);
    _data = ByteData.sublistView(_tail);
    _chunks.add((_tail, _data));
  }

  void byte(int x) {
    final offset = _next & _mask;
    if (offset == 0) {
      _grow();
    }
    _tail[offset] = x;
    _next++;
  }

  void word(int x) {
    final offset = _next & _mask;
    if (offset == 0) {
      _grow();
    }
    _data.setUint32(offset, x, .little);
    _next += 4;
  }

  int readWord(int i) => _chunks[i >>> _shift].$2.getUint32(i & _mask, .little);
  void setWord(int i, int v) =>
      _chunks[i >>> _shift].$2.setUint32(i & _mask, v, .little);

  void copy(Uint8List out, int start, int end, int source) {
    while (start < end) {
      final page = _chunks[source >>> _shift].$1;
      final skip = source & _mask;
      final n = end - start < _size - skip ? end - start : _size - skip;
      out.setRange(start, start + n, page, skip);
      start += n;
      source += n;
    }
  }

  Uint8List bytes() {
    final result = Uint8List(length);
    copy(result, 0, length, 0);
    return result;
  }
}

/// What the compiler asks of an instruction set under the conventions of one
/// platform. A target has one, and nothing else tells instruction sets apart.
abstract interface class Isa() {
  /// The bytes that the length of every instruction is a multiple of.
  int get instructionBytes;

  RegisterFile get registers;

  /// Whether vectors order lanes of words, and narrow lanes without a sign.
  ({bool words, bool unsigned}) get laneOrders;

  /// The words of the registers that an entry from C saves.
  int get bankWords;

  /// How the code behind a call names its handler.
  CatchMark get catchMark;

  /// The bytes of the storage that code of [compile] can name, by symbol.
  Map<String, int> get storage;

  /// The code of [function] as [symbol], which calls each function by the
  /// symbol that [symbolOf] gives. A host linker places what is [hostLinked].
  Fragment compile(
    LirFunction function,
    String symbol,
    String Function(Declaration) symbolOf, {
    Map<String, int> isolated = const {},
    bool hostLinked = false,
    bool frameRoots = false,
  });

  /// [compile] for a function of a program. Where some processors run it
  /// faster in another way, it has a body for each, and the first chooses.
  List<Fragment> compileChoices(
    LirFunction function,
    String symbol,
    String Function(Declaration) symbolOf, {
    Map<String, int> isolated = const {},
    bool hostLinked = false,
    bool frameRoots = false,
  });

  /// Orders the functions of a library that a host linker places.
  void pack(List<Fragment> functions);

  /// Throws an object to the handler that [search] finds.
  Fragment throwObject(
    String symbol, {
    required String search,
    required int saved,
    required String anchor,
    required int? caught,
  });

  /// Leaves the frame of an entry from C and has [thrower] throw.
  Fragment throwOutward(String symbol, {required String thrower});

  /// The entries that C calls for closures.
  Fragment trampolines(String symbol);

  /// Notes the frame before a call of C. [suspended] is where an isolate has
  /// the link, if there are several. [leaves] tells whether C can leave its
  /// functions.
  Fragment enterC(
    String symbol, {
    required int? suspended,
    required bool leaves,
  });

  /// Goes back to the frame that [enterC] noted.
  Fragment returnFromC(String symbol, {required int? suspended});

  /// Exchanges a word if it is as expected, where no instruction that every
  /// processor has does so.
  Fragment? compareExchange(String symbol);

  /// What makes the services that only this instruction set has, by symbol. If
  /// the one that tells of ciphers is none, every processor has instructions for
  /// them.
  Map<String, Fragment Function()> get services;

  /// The bytes behind [symbol] if code of [compile] made it for a constant.
  Uint8List? constant(String symbol);
}
