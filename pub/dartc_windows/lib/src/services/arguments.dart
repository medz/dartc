part of '../../services.dart';

final _commandLine = windowsFunction('GetCommandLineW');

const windowsStart = Declaration(library: 'dartc:runtime', name: 'start');

/// Where a program starts. It gives [main] the arguments in UTF-8, if that
/// [readsArguments], and ends the process with the result.
LirFunction startWindows(Declaration main, {required bool readsArguments}) {
  final f = WordBuilder(windowsStart), start = f.block();
  final zero = start.number(0);
  if (!readsArguments) {
    start.end = Return(
      start.call(_exitProcess, [
        start.call(main, [zero, zero]),
      ]),
    );
    return f.finish();
  }
  // A command line has at most 2^15 units, of up to three bytes each, and
  // half as many arguments. Pages that are not used take no memory.
  const pointers = 8 << 14, text = 4 << 15;
  final vector = start.call(_virtualAllocate, [
    zero,
    start.number(pointers + text),
    start.number(0x3000),
    start.number(4),
  ]);
  final line = start.offset(vector, pointers);
  start.call(_fromWide, [
    start.number(_utf8),
    zero,
    start.call(_commandLine, []),
    start.number(-1),
    line,
    start.number(text),
    zero,
    zero,
  ]);
  final run = _split(f, start, line, vector);
  run.end = Return(
    run.call(_exitProcess, [
      run.call(main, [run.parameters.single, vector]),
    ]),
  );
  return f.finish();
}

const _quote = 0x22, _backslash = 0x5c, _space = 0x20, _tab = 0x09;

/// What [startWindows] does with a command line, as a function of its own for
/// tests. It takes the line and the vector and returns how many arguments
/// there are, with the name of the program.
LirFunction splitWindowsArguments() {
  const declaration = Declaration(library: 'dartc:runtime', name: 'split');
  final f = WordBuilder(declaration), start = f.block(2);
  final [line, vector] = start.parameters;
  final done = _split(f, start, line, vector);
  done.end = Return(done.parameters.single);
  return f.finish();
}

/// Cuts [line], in UTF-8 and ended by a zero, into arguments in place, and
/// puts where each starts into [vector]. Returns the block that gets how many
/// there are, with the name of the program.
///
/// The rules are those of the C runtime of Microsoft. Spaces and tabs outside
/// of quotes end an argument. 2n backslashes before a quote stand for n, and
/// one more makes the quote a character, as a second quote does inside quotes.
/// In the name of the program a backslash is only itself.
WordBlock _split(WordBuilder f, WordBlock start, ValueId line, ValueId vector) {
  // Where to read and write, how many arguments are complete, whether this is
  // inside quotes and how many backslashes were just written.
  final next = f.block(5), begin = f.block(3);
  final [from, to, count, quoted, slashes] = next.parameters;
  // The name of the program is the first argument.
  start.end = Jump(begin.edge([line, line, start.number(0)]));
  _beginArgument(begin, next, vector);

  final character = next.add(LoadWord(from, .byte));
  final quote = f.block(), other = f.block();
  next.end = Branch(
    next.add(EqualI64(character, next.number(_quote))),
    quote.edge(),
    other.edge(),
  );

  // Half of the backslashes go again, rounded up. The quote is written in any
  // case, and counts if one of them or a second quote makes it a character.
  final escapes = quote.add(SelectI64(count, slashes, quote.number(0)));
  final back = quote.add(
    SubI64(to, quote.add(ShiftRightI64(quote.offset(escapes, 1), 1))),
  );
  quote.add(StoreWord(back, character, .byte));
  final odd = quote.add(AndI64(escapes, quote.number(1)));
  final after = quote.add(LoadWord(from, .byte, 1));
  final second = quote.add(
    AndI64(
      quote.add(EqualI64(after, quote.number(_quote))),
      quote.add(SelectI64(count, quoted, quote.number(0))),
    ),
  );
  final kept = quote.add(OrI64(odd, second));
  final taken = quote.add(UnsignedLessI64(odd, second));
  final toggle = quote.add(UnsignedLessI64(kept, quote.number(1)));
  quote.end = Jump(
    next.edge([
      quote.add(AddI64(quote.offset(from, 1), taken)),
      quote.add(AddI64(back, kept)),
      count,
      quote.add(XorI64(quoted, toggle)),
      quote.number(0),
    ]),
  );

  final blank = other.add(
    OrI64(
      other.add(EqualI64(character, other.number(_space))),
      other.add(EqualI64(character, other.number(_tab))),
    ),
  );
  final last = other.add(EqualI64(character, other.number(0)));
  final ends = other.add(
    OrI64(last, other.add(UnsignedLessI64(quoted, blank))),
  );
  final end = f.block(), plain = f.block();
  other.end = Branch(ends, end.edge(), plain.edge());
  plain.add(StoreWord(to, character, .byte));
  final backslash = plain.add(EqualI64(character, plain.number(_backslash)));
  plain.end = Jump(
    next.edge([
      plain.offset(from, 1),
      plain.offset(to, 1),
      count,
      quoted,
      plain.add(
        SelectI64(backslash, plain.offset(slashes, 1), plain.number(0)),
      ),
    ]),
  );
  return _nextArgument(f, end, begin, from, to, count, last);
}

/// Ends the argument at [to] and goes on at the start of the next one, if the
/// line has one. Returns the block for the end of the line.
WordBlock _nextArgument(
  WordBuilder f,
  WordBlock end,
  WordBlock begin,
  ValueId from,
  ValueId to,
  ValueId count,
  ValueId last,
) {
  final skip = f.block(1), over = f.block(), there = f.block();
  final done = f.block(1);
  end.add(StoreWord(to, end.number(0), .byte));
  final free = end.offset(to, 1);
  final complete = end.offset(count, 1);
  end.end = Branch(
    last,
    done.edge([complete]),
    skip.edge([end.offset(from, 1)]),
  );
  final at = skip.parameters.single;
  final character = skip.add(LoadWord(at, .byte));
  skip.end = Branch(
    skip.add(
      OrI64(
        skip.add(EqualI64(character, skip.number(_space))),
        skip.add(EqualI64(character, skip.number(_tab))),
      ),
    ),
    over.edge(),
    there.edge(),
  );
  over.end = Jump(skip.edge([over.offset(at, 1)]));
  there.end = Branch(
    character,
    begin.edge([at, free, complete]),
    done.edge([complete]),
  );
  return done;
}

/// Puts where the argument of [begin] starts into [vector] and reads it.
void _beginArgument(WordBlock begin, WordBlock next, ValueId vector) {
  final [from, to, count] = begin.parameters;
  final place = begin.add(AddI64(vector, begin.scaled(count, 8)));
  begin.add(StoreWord(place, to, .word));
  final zero = begin.number(0);
  begin.end = Jump(next.edge([from, to, count, zero, zero]));
}
