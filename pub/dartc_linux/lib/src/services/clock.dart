part of '../../services.dart';

const _askKernel = Declaration(library: 'linux', name: 'clock_gettime');
const _findClock = Declaration(library: 'linux', name: 'findClock');
const _initialStack = 'linux.stack', _clockAddress = 'linux.clock';

/// The kernel maps a library into each process that reads most clocks without
/// a system call. The first reading looks for it, and threads that look at
/// once store the same address.
LirFunction _readLinuxClock() {
  final f = WordBuilder(clockTime), start = f.block(2);
  final find = f.block()..cold = true, ask = f.block(1);
  final known = start.read(start.add(DataAddress(_clockAddress)), 0);
  start.end = Branch(known, ask.edge([known]), find.edge());
  final found = find.call(_findClock, []);
  find.write(find.add(DataAddress(_clockAddress)), 0, found);
  find.end = Jump(ask.edge([found]));
  ask.end = Return(
    ask.add(
      CallAddress(
        ask.parameters.single,
        start.parameters,
        abi: const CallSignature(),
      ),
    ),
  );
  return f.finish();
}

/// The address of `clock_gettime` in the library of the kernel, or of the
/// system call if there is none. The initial stack holds the count of the
/// arguments, their addresses, those of the environment, and pairs of a type
/// and a value. A zero ends each of the three.
LirFunction _searchLinuxClock(
  String Function(Declaration) symbol,
  String name,
) {
  const image = 33; // AT_SYSINFO_EHDR
  final f = WordBuilder(_findClock), start = f.block();
  final environment = f.block(1), pairs = f.block(1), other = f.block();
  final matching = f.block(), open = f.block(), none = f.block();
  final stack = start.read(start.add(DataAddress(_initialStack)), 0);
  final names = start.advance(stack, start.read(stack, 0), 8);
  start.end = Jump(environment.edge([start.offset(names, 16)]));
  final variable = environment.parameters.single;
  final next = environment.offset(variable, 8);
  environment.end = Branch(
    environment.read(variable, 0),
    environment.edge([next]),
    pairs.edge([next]),
  );
  final pair = pairs.parameters.single, type = pairs.read(pair, 0);
  pairs.end = Branch(type, other.edge(), none.edge());
  other.end = Branch(
    other.offset(type, -image),
    pairs.edge([other.offset(pair, 16)]),
    matching.edge(),
  );
  final elf = matching.read(pair, 8);
  matching.end = Branch(elf, open.edge(), none.edge());
  none.end = Return(none.add(DataAddress(symbol(_askKernel))));
  _searchSymbols(f, _dynamicPart(f, open, elf), none, name);
  return f.finish();
}

/// The address and the distance to the image of its table of dynamic entries.
WordBlock _dynamicPart(WordBuilder f, WordBlock open, ValueId elf) {
  final segments = f.block(1), found = f.block(2), table = f.block();
  final headers = open.add(AddI64(elf, open.read(elf, 32)));
  open.end = Jump(segments.edge([headers]));
  final at = segments.parameters.single;
  final type = segments.add(LoadWord(at, .word32));
  segments.end = Branch(
    segments.offset(type, -2), // PT_DYNAMIC, which each library has
    segments.edge([segments.offset(at, 56)]),
    table.edge(),
  );
  final start = table.add(AddI64(elf, table.read(at, 8)));
  final bias = table.distance(table.read(at, 16), start);
  table.end = Jump(found.edge([start, bias]));
  return found;
}

/// Compares the name of each symbol. The hash table tells their number.
void _searchSymbols(
  WordBuilder f,
  WordBlock found,
  WordBlock none,
  String name,
) {
  final entries = f.block(4), entry = f.block(), known = f.block();
  final count = f.block(), symbols = f.block(1), compare = f.block();
  final done = f.block();
  final [start, bias] = found.parameters;
  final zero = found.number(0);
  found.end = Jump(entries.edge([start, zero, zero, zero]));
  final [at, hashes, strings, table] = entries.parameters;
  final tag = entries.read(at, 0);
  entries.end = Branch(tag, entry.edge(), known.edge());
  final address = entry.add(AddI64(bias, entry.read(at, 8)));
  ValueId choose(int wanted, ValueId old) =>
      entry.add(SelectI64(entry.offset(tag, -wanted), old, address));
  entry.end = Jump(
    entries.edge([
      entry.offset(at, 16),
      choose(4, hashes), // DT_HASH, DT_STRTAB and DT_SYMTAB
      choose(5, strings),
      choose(6, table),
    ]),
  );
  known.end = Branch(hashes, count.edge(), none.edge());
  count.end = Jump(symbols.edge([count.add(LoadWord(hashes, .word32, 4))]));
  final left = symbols.parameters.single;
  symbols.end = Branch(left, compare.edge(), none.edge());
  final index = compare.offset(left, -1);
  final record = compare.advance(table, index, 24);
  final text = compare.add(
    AddI64(strings, compare.add(LoadWord(record, .word32))),
  );
  compare.end = Branch(
    _differs(compare, text, ascii.encode('$name\x00')),
    symbols.edge([index]),
    done.edge(),
  );
  done.end = Return(done.add(AddI64(bias, done.read(record, 8))));
}

/// Zero if the bytes at [at] are those of [name], which has at least a word.
ValueId _differs(WordBlock block, ValueId at, Uint8List name) {
  final data = ByteData.sublistView(name), last = name.length - 8;
  return [for (var i = 0; i < last; i += 8) i, last]
      .map(
        (i) => block.add(
          XorI64(
            block.add(LoadWord(at, .word, i)),
            block.number(data.getInt64(i, .little)),
          ),
        ),
      )
      .reduce((a, b) => block.add(OrI64(a, b)));
}
