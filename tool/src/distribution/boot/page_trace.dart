import 'dart:convert';
import 'dart:typed_data';

import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'kernel.dart';
import 'page_format.dart';
import 'macos_pages.dart' show pageInstallName, pageInstallSignature;

const _state = '.trace.pages', _handler = '.trace.read';
final _fault = LirSignature([word, ptr, ptr]);
final _calls = {
  'mprotect': LirSignature([ptr, word, word], word),
  'open': LirSignature([ptr, word], word),
  'write': LirSignature([word, ptr, word], word),
  'sigaction': LirSignature([word, ptr, ptr], word),
  'getpagesize': LirSignature([], word),
  '_exit': LirSignature([word]),
};
final _expand = LirSignature(List.filled(5, word), word);

/// The training executable protects its restored immutable data. Its first
/// read of a system page records all logical pages before publishing it.
LirModule pageTrace(Target target, String path, int plain, int wire) {
  final mac = target.system == OperatingSystem.macos;
  final count = plain ~/ packedPageBytes, ids = ByteData(count * 4);
  for (var i = 0; i < count; i++) {
    ids.setUint32(4 * i, i, Endian.little);
  }
  return LirModule(
    functions: [_install(mac, plain, wire), _read(mac)],
    externals: [
      for (final e in _calls.entries) LirExternal(e.key, e.value),
      LirExternal('.page.expand', _expand),
    ],
    data: [
      LirData(_state, List.filled(384, 0), writable: true),
      LirData('.trace.path', [...utf8.encode(path), 0]),
      LirData('.trace.ids', ids.buffer.asUint8List()),
    ],
  );
}

extension on LirBlock {
  LirValue addr(String n) => add(SymbolAddress(n));
  LirValue call(String n, List<LirValue> xs) => add(Call(n, _calls[n]!, xs));
  LirValue nil() => add(Convert(.intToPtr, c(0)));
}

LirFunction _install(bool mac, int plain, int bytes) {
  final e = LirBlock(pageInstallSignature.parameters),
      begin = LirBlock(),
      bad = LirBlock();
  final [base, end, text, wire] = e.parameters;
  final state = e.addr(_state), scratch = e.plus(state, e.c(224));
  e.put(.ptr, state, base);
  final page = e.call('getpagesize', []);
  final mask = e.op(.sub, e.c(0), page);
  final start = e.op(
    .and,
    e.op(.add, e.num(base), e.op(.sub, page, e.c(1))),
    mask,
  );
  final stop = e.op(.and, e.num(end), mask);
  e.put(.i64, state, start, 8);
  e.put(.i64, state, stop, 16);
  e.put(.i64, state, page, 24);
  e.put(.ptr, scratch, text);
  e.put(.ptr, scratch, base, 8);
  final ok = e.add(
    Call('.page.expand', _expand, [
      e.num(wire),
      e.num(e.plus(wire, e.c(bytes))),
      e.num(base),
      e.num(e.plus(base, e.c(plain))),
      e.num(scratch),
    ]),
  );
  e.choose(ok, begin, bad);
  final fd = begin.call('open', [begin.addr('.trace.path'), begin.c(1)]);
  begin.put(.i64, state, fd, 32);
  final action = begin.plus(state, begin.c(64));
  begin.put(.ptr, action, begin.addr(_handler));
  begin.put(.i32, action, begin.c(mac ? 64 : 4), mac ? 12 : 136);
  final segv = begin.call('sigaction', [begin.c(11), action, begin.nil()]);
  final bus = mac
      ? begin.call('sigaction', [begin.c(10), action, begin.nil()])
      : begin.c(0);
  final prot = begin.call('mprotect', [
    begin.add(Convert(.intToPtr, start)),
    begin.op(.sub, stop, start),
    begin.c(0),
  ]);
  final success = begin.add(
    Compare(.eq, begin.op(.or, segv, begin.op(.or, bus, prot)), begin.c(0)),
  );
  begin.end(Return(success));
  bad.end(Return(bad.c(0)));
  return LirFunction(pageInstallName, pageInstallSignature, [e, begin, bad]);
}

LirFunction _read(bool mac) {
  final e = LirBlock(_fault.parameters), valid = LirBlock(), fail = LirBlock();
  final s = e.addr(_state), addr = e.get(.i64, e.parameters[1], mac ? 24 : 16);
  final lo = e.get(.i64, s, 8), hi = e.get(.i64, s, 16);
  final owned = e.add(Compare(.ult, e.op(.sub, addr, lo), e.op(.sub, hi, lo)));
  e.choose(owned, valid, fail);
  final size = valid.get(.i64, s, 24),
      start = valid.op(.and, addr, valid.op(.sub, valid.c(0), size));
  final offset = valid.op(.sub, start, valid.num(valid.get(.ptr, s)));
  final id = valid.op(.shr, offset, valid.c(packedPageShift));
  final ids = valid.plus(
    valid.addr('.trace.ids'),
    valid.op(.shl, id, valid.c(2)),
  );
  final n = valid.op(
    .shr,
    valid.op(.add, size, valid.c(packedPageBytes - 1)),
    valid.c(packedPageShift),
  );
  valid.call('write', [
    valid.get(.i64, s, 32),
    ids,
    valid.op(.shl, n, valid.c(2)),
  ]);
  valid.call('mprotect', [
    valid.add(Convert(.intToPtr, start)),
    size,
    valid.c(1),
  ]);
  valid.end(Return());
  fail.call('_exit', [fail.c(121)]);
  fail.end(Return());
  return LirFunction(_handler, _fault, [e, valid, fail]);
}
