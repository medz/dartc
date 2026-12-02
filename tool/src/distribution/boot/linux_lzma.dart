import 'dart:convert';

import 'package:dartc_compiler/lir.dart';

import 'kernel.dart';

const findLinuxLzma = '.page.findLzma';
final findLinuxLzmaSignature = LirSignature([]);
const _state = '.lzma.state',
    _allocate = '.lzma.allocate',
    _release = '.lzma.release';
const _filters = 8, _allocator = 40, _property = 64;
final _open = LirSignature([ptr, word], ptr),
    _symbol = LirSignature([ptr, ptr], ptr);
final _properties = LirSignature([ptr, ptr, ptr, word], word);
final _raw = LirSignature([ptr, ptr, ptr, ptr, word, ptr, ptr, word], word);
final _map = LirSignature([ptr, word, word, word, word, word], ptr);
final _unmap = LirSignature([ptr, word], word);
final _alloc = LirSignature([ptr, word, word], ptr),
    _free = LirSignature([ptr, ptr]);
final _decode = LirSignature(List.filled(5, word), word);

/// An optional liblzma decoder for the standalone ELF. Discovery runs before
/// the fault handler, and decoding uses private mappings for its workspace.
LirModule linuxLzma() => LirModule(
  functions: [_discover(), _allocateMemory(), _freeMemory(), _decodeGroup()],
  data: [
    LirData(_state, List.filled(72, 0), writable: true),
    for (final (key, value) in [
      ('library', 'liblzma.so.5'),
      ('properties', 'lzma_properties_decode'),
      ('raw', 'lzma_raw_buffer_decode'),
    ])
      LirData('.lzma.$key', [...utf8.encode(value), 0]),
  ],
  externals: [
    LirExternal('dlopen', _open),
    LirExternal('dlsym', _symbol),
    LirExternal('mmap', _map),
    LirExternal('munmap', _unmap),
    LirExternal('.page.rawLzma', _decode),
  ],
);

extension on LirBlock {
  LirValue symbol(String name) => add(SymbolAddress(name));
  LirValue pointer(LirValue n) => add(Convert(.intToPtr, n));
  LirValue at(LirValue address, int offset) => plus(address, c(offset));
  LirValue equal(LirValue a, LirValue b) => add(Compare(.eq, a, b));
  LirValue lookup(LirValue handle, String name) =>
      add(Call('dlsym', _symbol, [handle, symbol('.lzma.$name')]));
}

LirFunction _discover() {
  final entry = LirBlock(), lookup = LirBlock(), options = LirBlock();
  final configure = LirBlock(), ready = LirBlock(), done = LirBlock();
  final handle = entry.add(
    Call('dlopen', _open, [entry.symbol('.lzma.library'), entry.c(2)]),
  );
  entry.choose(entry.num(handle), lookup, done);
  final raw = lookup.lookup(handle, 'raw');
  lookup.choose(lookup.num(raw), options, done);
  final properties = options.lookup(handle, 'properties');
  options.choose(options.num(properties), configure, done);
  final state = configure.symbol(_state);
  // LZMA2 with a 64 MiB dictionary, terminated by LZMA_VLI_UNKNOWN.
  configure.put(.i64, state, configure.c(0x21), _filters);
  configure.put(.i64, state, configure.c(-1), _filters + 16);
  configure.put(.u8, state, configure.c(28), _property);
  configure.put(.ptr, state, configure.symbol(_allocate), _allocator);
  configure.put(.ptr, state, configure.symbol(_release), _allocator + 8);
  final status = configure.add(
    CallIndirect(properties, _properties, [
      configure.at(state, _filters),
      configure.pointer(configure.c(0)),
      configure.at(state, _property),
      configure.c(1),
    ]),
  );
  configure.choose(status, done, ready);
  ready.put(.ptr, state, raw);
  ready.go(done);
  done.end(Return());
  return LirFunction(findLinuxLzma, findLinuxLzmaSignature, [
    entry,
    lookup,
    options,
    configure,
    ready,
    done,
  ]);
}

LirFunction _allocateMemory() {
  final entry = LirBlock(_alloc.parameters),
      success = LirBlock(),
      failed = LirBlock();
  // liblzma always requests one element. The mapping length precedes the
  // aligned payload so free does not use the allocator of interrupted code.
  final bytes = entry.op(.add, entry.parameters[2], entry.c(16));
  final result = entry.add(
    Call('mmap', _map, [
      entry.pointer(entry.c(0)),
      bytes,
      entry.c(3),
      entry.c(0x22),
      entry.c(-1),
      entry.c(0),
    ]),
  );
  entry.choose(entry.equal(entry.num(result), entry.c(-1)), failed, success);
  success.put(.i64, result, bytes);
  success.end(Return(success.at(result, 16)));
  failed.end(Return(failed.pointer(failed.c(0))));
  return LirFunction(_allocate, _alloc, [entry, success, failed]);
}

LirFunction _freeMemory() {
  final entry = LirBlock(_free.parameters),
      release = LirBlock(),
      done = LirBlock();
  final pointer = entry.parameters[1];
  entry.choose(entry.num(pointer), release, done);
  final base = release.at(pointer, -16);
  release.add(Call('munmap', _unmap, [base, release.get(.i64, base)]));
  release.go(done);
  done.end(Return());
  return LirFunction(_release, _free, [entry, release, done]);
}

LirFunction _decodeGroup() {
  final entry = LirBlock(_decode.parameters),
      system = LirBlock(),
      check = LirBlock();
  final fallback = LirBlock(), done = LirBlock();
  final state = entry.symbol(_state), address = entry.get(.ptr, state);
  entry.choose(entry.num(address), system, fallback);
  final [input, end, output, limit, work] = entry.parameters;
  final used = system.pointer(work), written = system.at(used, 8);
  final bytes = system.op(.sub, end, input),
      size = system.op(.sub, limit, output);
  system.put(.i64, used, system.c(0));
  system.put(.i64, written, system.c(0));
  final status = system.add(
    CallIndirect(address, _raw, [
      system.at(state, _filters),
      system.at(state, _allocator),
      system.pointer(input),
      used,
      bytes,
      system.pointer(output),
      written,
      size,
    ]),
  );
  system.choose(status, fallback, check);
  final consumed = check.equal(check.get(.i64, used), bytes),
      filled = check.equal(check.get(.i64, written), size);
  check.choose(check.op(.and, consumed, filled), done, fallback);
  done.end(Return(done.c(1)));
  fallback.end(
    Return(fallback.add(Call('.page.rawLzma', _decode, entry.parameters))),
  );
  return LirFunction('.page.lzma', _decode, [
    entry,
    system,
    check,
    done,
    fallback,
  ]);
}
