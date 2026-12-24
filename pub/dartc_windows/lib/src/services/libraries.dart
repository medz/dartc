part of '../../services.dart';

final _load = windowsFunction('LoadLibraryExW');
final _free = windowsFunction('FreeLibrary');
final _function = windowsFunction('GetProcAddress');
final _module = windowsFunction('GetModuleHandleExW');
final _moduleName = windowsFunction('GetModuleFileNameW');
final _openFile = windowsFunction('CreateFileW');
final _finalPath = windowsFunction('GetFinalPathNameByHandleW');
final _modules = windowsFunction('K32EnumProcessModules');

/// Where the executable lies, in UTF-8 and with the last separator. The
/// caller frees it.
const windowsDirectory = Declaration(
  library: windowsLibrary,
  name: 'dartc.directory',
);

final _windowsLibraryCalls = {
  _load: 3,
  _free: 1,
  _function: 2,
  _module: 3,
  _moduleName: 3,
  _openFile: 7,
  _finalPath: 4,
  _modules: 4,
  _place: 1,
  nativeAllocate: 1,
  nativeFree: 1,
};

const _place = Declaration(library: windowsLibrary, name: 'dartc.place');

// Windows ends a path at 2^15 units.
const _pathUnits = 1 << 15;

/// Opens, searches and closes libraries. The handle of the process is that of
/// its executable, and a search through it covers all that is loaded.
final Map<Declaration, LirFunction Function()> _windowsLibraries = {
  openLibrary: _openLibrary,
  findSymbol: _findSymbol,
  closeLibrary: () => _wrap(closeLibrary, 1, (b, p) => b.call(_free, p)),
  _place: _placeName,
  windowsDirectory: () => _wrap(windowsDirectory, 0, (b, _) {
    final zero = b.number(0), size = b.number(3 * _pathUnits);
    final none = b.add(StackSpace(8));
    b.write(none, 0, zero);
    final path = b.call(_place, [none]);
    final text = b.call(nativeAllocate, [size]);
    b
      ..call(_fromWide, [
        b.number(_utf8),
        zero,
        path,
        b.number(-1),
        text,
        size,
        zero,
        zero,
      ])
      ..call(nativeFree, [path]);
    return text;
  }),
};

/// The mode tells a library beside the executable from one that Windows
/// searches for. Without a name it is the process.
LirFunction _openLibrary() {
  final f = WordBuilder(openLibrary), start = f.block(2);
  final [name, beside] = start.parameters;
  final process = f.block(), named = f.block();
  start.end = Branch(name, named.edge(), process.edge());
  final own = process.add(StackSpace(8));
  final zero = process.number(0);
  process.call(_module, [zero, zero, own]);
  process.end = Return(process.read(own, 0));
  final near = f.block(), far = f.block(), open = f.block(2);
  named.end = Branch(beside, near.edge(), far.edge());
  // Its own directory also holds what the library needs.
  const alteredSearch = 8;
  near.end = Jump(
    open.edge([
      near.call(_place, [name]),
      near.number(alteredSearch),
    ]),
  );
  final path = far.call(nativeAllocate, [far.number(2 * _pathUnits)]);
  far
    ..write(path, 0, far.number(0))
    .._widen(name, path, _pathUnits);
  far.end = Jump(open.edge([path, far.number(0)]));
  final [text, flags] = open.parameters;
  final handle = open.call(_load, [text, open.number(0), flags]);
  open.call(nativeFree, [text]);
  open.end = Return(handle);
  return f.finish();
}

extension on WordBlock {
  void _widen(ValueId text, ValueId to, int units) => call(_toWide, [
    number(_utf8),
    number(0),
    text,
    number(-1),
    to,
    number(units),
  ]);
}

/// The name behind the directory of the executable, in UTF-16. The program may
/// have been started through links, which do not move its libraries.
LirFunction _placeName() {
  final f = WordBuilder(_place), start = f.block(1);
  final path = start.call(nativeAllocate, [start.number(4 * _pathUnits)]);
  final zero = start.number(0), units = start.number(_pathUnits);
  final given = start.status(_moduleName, [zero, path, units]);
  const sharesAll = 7, isThere = 3;
  final file = start.call(_openFile, [
    ...[path, zero, start.number(sharesAll), zero],
    ...[start.number(isThere), zero, zero],
  ]);
  final length = start.status(_finalPath, [file, path, units, zero]);
  start.call(windowsCloseHandle, [file]);
  final direct = f.block(), back = f.block(1), end = f.block();
  start.end = Branch(
    length,
    direct.edge(),
    back.edge([start.add(AddI64(path, start.scaled(given, 2)))]),
  );
  // It starts with `\\?\`. A drive has a colon and a separator after that, and
  // a share `UNC\`, whose last two units become what starts its name.
  direct.add(StoreWord(direct.offset(path, 12), direct.number(0x5c), .half));
  final colon = direct.add(LoadWord(direct.offset(path, 10), .half));
  final skipped = direct.add(
    SelectI64(
      direct.add(EqualI64(colon, direct.number(0x3a))),
      direct.number(8),
      direct.number(12),
    ),
  );
  final bytes = direct.add(SubI64(direct.scaled(length, 2), skipped));
  direct
    ..call(_moveMemory, [
      path,
      direct.add(AddI64(path, skipped)),
      direct.offset(bytes, 2),
    ])
    ..end = Jump(back.edge([direct.add(AddI64(path, bytes))]));
  // The path of a module is absolute, so it has a separator.
  final at = back.parameters.single;
  final unit = back.add(LoadWord(back.offset(at, -2), .half));
  back.end = Branch(
    back.add(EqualI64(unit, back.number(0x5c))),
    end.edge(),
    back.edge([back.offset(at, -2)]),
  );
  end._widen(start.parameters.single, at, _pathUnits);
  end.end = Return(path);
  return f.finish();
}

LirFunction _findSymbol() {
  final f = WordBuilder(findSymbol), start = f.block(2);
  final [library, name] = start.parameters;
  final zero = start.number(0), own = start.add(StackSpace(8));
  final all = f.block(), one = f.block();
  // This handle holds no reference.
  start.call(_module, [start.number(2), zero, own]);
  final other = start.add(SubI64(library, start.read(own, 0)));
  final named = start.add(SelectI64(library, other, zero));
  start.end = Branch(named, one.edge(), all.edge());
  one.end = Return(one.call(_function, [library, name]));

  final self = all.number(_thisProcess), needed = all.add(StackSpace(8));
  all.call(_modules, [self, zero, zero, needed]);
  final bytes = all.add(LoadWord(needed, .word32));
  final list = all.call(nativeAllocate, [bytes]);
  all.call(_modules, [self, list, bytes, needed]);
  final held = minimum(all, bytes, all.add(LoadWord(needed, .word32)));
  final next = f.block(1), look = f.block(), done = f.block(1);
  all.end = Jump(next.edge([zero]));
  final at = next.parameters.single;
  next.end = Branch(
    next.add(SignedLessI64(at, held)),
    look.edge(),
    done.edge([zero]),
  );
  final module = look.read(look.add(AddI64(list, at)), 0);
  final address = look.call(_function, [module, name]);
  look.end = Branch(
    address,
    done.edge([address]),
    next.edge([look.offset(at, 8)]),
  );
  done.call(nativeFree, [list]);
  final found = done.parameters.single;
  final kept = f.block(), runtime = f.block();
  done.end = Branch(found, kept.edge(), runtime.edge());
  kept.end = Return(found);
  runtime.end = Return(_inRuntime(runtime, name));
  return f.finish();
}

/// The process of `dart` also has the functions of the C runtime of Windows. A
/// program imports nothing of it, so it is loaded for a name that no module
/// has.
ValueId _inRuntime(WordBlock b, ValueId name) {
  // `ucrtbase.dll` in UTF-16.
  const units = [0x0074007200630075, 0x0065007300610062, 0x006c006c0064002e, 0];
  final file = b.add(StackSpace(8 * units.length));
  for (final (i, word) in units.indexed) {
    b.write(file, 8 * i, b.number(word));
  }
  const fromSystem = 0x800;
  final zero = b.number(0);
  final library = b.call(_load, [file, zero, b.number(fromSystem)]);
  return b.call(_function, [library, name]);
}
