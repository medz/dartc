import 'dart:convert' show utf8;
import 'dart:typed_data';

import 'package:dartc_ir/lir.dart';
import 'package:dartc_ir/ssa.dart';
import 'package:dartc_ir/verify.dart' show verifyLir;
import 'package:dartc_ir/word_builder.dart';

/// The symbol that starts a macOS command with bundled libraries.
const searchPathEntry = 'dartc.search.entry';

/// dyld prefers files that `DYLD_*` variables name to the path that a
/// program gives dlopen. An explicit placement must not change its supplier,
/// so look for such files before anything runs, whichever backend opens the
/// library. The variables still apply to every other library.
///
/// [libraries] has the ID of each file in `lib/`, by name.
({List<LirFunction> functions, Map<String, Uint8List> constants})
guardSearchPath(Map<String, String> libraries) {
  final functions = [
    _entry(),
    _search(libraries.length),
    _eachPart(_directories, _checkDirectory),
    _directory(),
    _eachPart(_suffixes, _checkFile),
    _file(),
    _print(),
  ];
  final arities = {
    for (final f in functions) f.declaration: f.parameters.length,
    guardedEntry: 4,
    ..._imports,
  };
  for (final f in functions) {
    verifyLir(f, arities);
  }
  final table = StringBuffer();
  for (final MapEntry(key: name, value: id) in libraries.entries) {
    // dyld puts an image suffix before the last dot, or else at the end.
    final dot = name.lastIndexOf('.');
    final stem = dot < 0 ? name : name.substring(0, dot);
    table.write('$stem\x00${name.substring(stem.length)}\x00$id\x00');
  }
  return (
    functions: functions,
    constants: {
      _table: utf8.encode('$table'),
      for (final text in _texts) _symbol(text): utf8.encode('$text\x00'),
    },
  );
}

/// The program's own entry, which the guard calls.
const guardedEntry = Declaration(library: 'dartc.search', name: 'program');

String searchPathSymbol(Declaration id) =>
    id.library == 'libc' ? id.name : '${id.library}.${id.name}';

final Iterable<Declaration> searchPathImports = _imports.keys;

const _start = Declaration(library: 'dartc.search', name: 'entry');
const _check = Declaration(library: 'dartc.search', name: 'check');
const _directories = Declaration(library: 'dartc.search', name: 'directories');
const _checkDirectory = Declaration(library: 'dartc.search', name: 'directory');
const _suffixes = Declaration(library: 'dartc.search', name: 'suffixes');
const _checkFile = Declaration(library: 'dartc.search', name: 'file');
const _printText = Declaration(library: 'dartc.search', name: 'print');
const _table = 'dartc.search.table';

const _getenv = Declaration(library: 'libc', name: 'getenv');
const _dladdr = Declaration(library: 'libc', name: 'dladdr');
const _strrchr = Declaration(library: 'libc', name: 'strrchr');
const _strlcpy = Declaration(library: 'libc', name: 'strlcpy');
const _strlcat = Declaration(library: 'libc', name: 'strlcat');
const _strlen = Declaration(library: 'libc', name: 'strlen');
const _strncmp = Declaration(library: 'libc', name: 'strncmp');
const _strdup = Declaration(library: 'libc', name: 'strdup');
const _strsep = Declaration(library: 'libc', name: 'strsep');
const _free = Declaration(library: 'libc', name: 'free');

/// `stat` with 64-bit inode numbers, which not every target calls so.
const fileStatus = Declaration(library: 'libc', name: 'stat');
const _write = Declaration(library: 'libc', name: 'write');
const _exit = Declaration(library: 'libc', name: 'exit');
final _imports = {
  _getenv: 1,
  _dladdr: 2,
  _strrchr: 2,
  _strlcpy: 3,
  _strlcat: 3,
  _strlen: 1,
  _strncmp: 3,
  _strdup: 1,
  _strsep: 2,
  _free: 1,
  fileStatus: 2,
  _write: 3,
  _exit: 1,
};

const _suffixVariable = 'DYLD_IMAGE_SUFFIX';
const _pathVariable = 'DYLD_LIBRARY_PATH';
const _tokens = ['@executable_path', '@loader_path'];
const _texts = [
  _suffixVariable,
  _pathVariable,
  ..._tokens,
  '',
  '/',
  '/lib',
  '/..',
  ':',
  'Asset ',
  ': ',
  ' would replace ',
  ' because of a DYLD_ variable.\n',
];

String _symbol(String text) => 'dartc.search.text.${_texts.indexOf(text)}';

extension on WordBlock {
  ValueId call(Declaration target, List<ValueId> arguments) =>
      add(CallDirect(target, arguments));
  ValueId text(String text) => add(DataAddress(_symbol(text)));
}

/// main receives argc, argv, envp and apple from dyld.
LirFunction _entry() {
  final f = WordBuilder(_start), b = f.block(4);
  final check = f.block()..cold = true, run = f.block();
  final suffixes = b.call(_getenv, [b.text(_suffixVariable)]);
  final paths = b.call(_getenv, [b.text(_pathVariable)]);
  b.end = Branch(b.add(OrI64(suffixes, paths)), check.edge(), run.edge());
  check.call(_check, [suffixes, paths]);
  check.end = Jump(run.edge());
  run.end = Return(run.call(guardedEntry, b.parameters));
  return f.finish();
}

const _pathMax = 1024; // sys/syslimits.h, which bounds what dyld can open.

/// For each library find the file that dyld would open: the first in the
/// listed directories, or else the placed one with a suffix.
LirFunction _search(int count) {
  final f = WordBuilder(_check), b = f.block(2);
  final [suffixes, paths] = b.parameters;
  final loop = f.block(2), listed = f.block(), beside = f.block();
  final suffixed = f.block(), next = f.block(), done = f.block();
  final info = b.add(StackSpace(32)), own = b.add(StackSpace(_pathMax));
  final size = b.number(_pathMax), table = b.add(DataAddress(_table));
  b.call(_dladdr, [table, info]);
  b.call(_strlcpy, [own, b.add(LoadWord(info, .word)), size]);
  final slash = b.call(_strrchr, [own, b.number(47)]);
  b.add(StoreWord(slash, b.number(0), .byte));
  b.call(_strlcat, [own, b.text('/lib'), size]);
  b.end = Jump(loop.edge([table, b.number(count)]));
  final [stem, left] = loop.parameters;
  loop.end = Branch(paths, listed.edge(), beside.edge());
  final found = listed.call(_directories, [paths, suffixes, stem, own]);
  listed.end = Branch(found, next.edge(), beside.edge());
  beside.end = Branch(suffixes, suffixed.edge(), next.edge());
  suffixed.call(_suffixes, [suffixes, own, stem, own]);
  suffixed.end = Jump(next.edge());
  final rest = next.add(SubI64(left, next.number(1)));
  final id = _after(next, _after(next, stem));
  next.end = Branch(rest, loop.edge([_after(next, id), rest]), done.edge());
  done.end = Return(done.number(0));
  return f.finish();
}

/// Call [body] with each part of a list that colons separate, up to the
/// first that finds the library.
LirFunction _eachPart(Declaration name, Declaration body) {
  final f = WordBuilder(name), b = f.block(4);
  final [list, ...rest] = b.parameters;
  final loop = f.block(), use = f.block(), done = f.block(1);
  final copy = b.call(_strdup, [list]), cell = b.add(StackSpace(8));
  b.add(StoreWord(cell, copy, .word));
  b.end = Jump(loop.edge());
  final part = loop.call(_strsep, [cell, loop.text(':')]);
  loop.end = Branch(part, use.edge(), done.edge([part]));
  final found = use.call(body, [part, ...rest]);
  use.end = Branch(found, done.edge([found]), loop.edge());
  done.call(_free, [copy]);
  done.end = Return(done.parameters.single);
  return f.finish();
}

/// Check a library in one directory, first with the suffixes. Two tokens
/// stand for the executable's directory. dyld skips any other `@` name.
LirFunction _directory() {
  final f = WordBuilder(_checkDirectory), b = f.block(4);
  final [given, suffixes, stem, own] = b.parameters;
  final open = f.block(1), suffixed = f.block(), plain = f.block();
  final done = f.block(1);
  final expanded = b.add(StackSpace(_pathMax)), size = b.number(_pathMax);
  var at = b;
  for (final token in _tokens) {
    final match = f.block(), longer = f.block();
    final expand = f.block(), other = f.block();
    final n = at.number(token.length);
    final order = at.call(_strncmp, [given, at.text(token), n]);
    at.end = Branch(at.add(ZeroExtendI32(order)), other.edge(), match.edge());
    final after = match.add(LoadWord(given, .byte, token.length));
    match.end = Branch(after, longer.edge(), expand.edge());
    final slash = longer.add(XorI64(after, longer.number(0x2f)));
    longer.end = Branch(slash, done.edge([longer.number(0)]), expand.edge());
    expand.call(_strlcpy, [expanded, own, size]);
    expand.call(_strlcat, [expanded, expand.text('/..'), size]);
    expand.call(_strlcat, [expanded, expand.add(AddI64(given, n)), size]);
    expand.end = Jump(open.edge([expanded]));
    at = other;
  }
  final first = at.add(LoadWord(given, .byte));
  at.end = Branch(
    at.add(XorI64(first, at.number(0x40))),
    open.edge([given]),
    done.edge([at.number(0)]),
  );
  final directory = open.parameters.single;
  open.end = Branch(suffixes, suffixed.edge(), plain.edge());
  final found = suffixed.call(_suffixes, [suffixes, directory, stem, own]);
  suffixed.end = Branch(found, done.edge([found]), plain.edge());
  final last = plain.call(_checkFile, [plain.text(''), directory, stem, own]);
  plain.end = Jump(done.edge([last]));
  done.end = Return(done.parameters.single);
  return f.finish();
}

ValueId _after(WordBlock b, ValueId text) =>
    b.offset(b.add(AddI64(text, b.call(_strlen, [text]))), 1);

/// Whether the file exists. Refuse one that is not the placed library.
LirFunction _file() {
  final f = WordBuilder(_checkFile), b = f.block(4);
  final [suffix, directory, stem, own] = b.parameters;
  final exists = f.block(), same = f.block();
  final refuse = f.block()..cold = true, done = f.block(1);
  final extension = _after(b, stem), size = b.number(_pathMax);
  (ValueId, ValueId) open(WordBlock b, ValueId directory, ValueId suffix) {
    final path = b.add(StackSpace(_pathMax)), status = b.add(StackSpace(144));
    b.call(_strlcpy, [path, directory, size]);
    for (final part in [b.text('/'), stem, suffix, extension]) {
      b.call(_strlcat, [path, part, size]);
    }
    return (path, status);
  }

  final (path, found) = open(b, directory, suffix);
  final absent = b.add(ZeroExtendI32(b.call(fileStatus, [path, found])));
  b.end = Branch(absent, done.edge([b.number(0)]), exists.edge());
  final (placed, wanted) = open(exists, own, exists.text(''));
  final missing = exists.add(
    ZeroExtendI32(exists.call(fileStatus, [placed, wanted])),
  );
  exists.end = Branch(missing, refuse.edge(), same.edge());
  // struct stat has a 32-bit st_dev first and a 64-bit st_ino at 8.
  ValueId differs(AccessWidth width, int at) => same.add(
    XorI64(
      same.add(LoadWord(found, width, at)),
      same.add(LoadWord(wanted, width, at)),
    ),
  );
  same.end = Branch(
    same.add(OrI64(differs(.word32, 0), differs(.word, 8))),
    refuse.edge(),
    done.edge([same.number(1)]),
  );
  for (final part in [
    refuse.text('Asset '),
    _after(refuse, extension),
    refuse.text(': '),
    path,
    refuse.text(' would replace '),
    placed,
    refuse.text(' because of a DYLD_ variable.\n'),
  ]) {
    refuse.call(_printText, [part]);
  }
  refuse.call(_exit, [refuse.number(1)]);
  refuse.end = Jump(done.edge([refuse.number(1)]));
  done.end = Return(done.parameters.single);
  return f.finish();
}

LirFunction _print() {
  final f = WordBuilder(_printText), b = f.block(1);
  final text = b.parameters.single;
  b.call(_write, [
    b.number(2),
    text,
    b.call(_strlen, [text]),
  ]);
  b.end = Return(b.number(0));
  return f.finish();
}
