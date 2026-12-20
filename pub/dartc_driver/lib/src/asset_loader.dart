part of '../dartc_driver.dart';

typedef _Request = ({String? id, String? symbol});
typedef _AssetImage = ({Map<String, int> storage, Uint8List? index});

String _slot(Declaration resolver) => '${_serviceSymbol(resolver)}.address';

/// A reference to a resolver is an effectful call in MIR. Only references
/// left in the executable after selection and optimization cause placement.
final class _Assets(final Map<Declaration, int>? signatures) {
  final _resolvers = <_Request, Declaration>{};

  Declaration request(String? id, {String? symbol}) =>
      _resolvers.putIfAbsent((id: id, symbol: symbol), () {
        final d = (library: 'dartc:asset', name: '${_resolvers.length}');
        signatures?[d] = id == null ? 2 : 1;
        return d;
      });

  bool owns(Declaration id) =>
      id.library == 'dartc:asset' && _resolvers.containsValue(id);

  /// A typed handler needs a bound on every generated frame before
  /// selection. The same LIR gives the bound without claiming a demand
  /// for a body that may be discarded later.
  Map<Declaration, int> frames(AssetDemands? assets, Target target) {
    if (_resolvers.isEmpty) return const {};
    final loader = _AssetLoader(target.system == .macos, (_) => '');
    final uses = AssetDemands(assets?.supplies ?? const {});
    return callFrameBounds(
      _helpers(loader, Map.of(_resolvers), uses),
      indirectBytes: 0,
      frameBytes: wordServiceFrameBound,
    );
  }

  _AssetImage emit(
    CompiledCode code,
    AssetDemands? demands,
    Target target,
    String Function(StringData) literal,
    Fragment Function(LirFunction) compile,
  ) {
    const none = (storage: <String, int>{}, index: null);
    if (_resolvers.isEmpty) return none;
    final called = {
      for (final f in code.fragments)
        for (final r in f.relocations) r.symbol,
    };
    final live = {
      for (final entry in _resolvers.entries)
        if (called.contains(_serviceSymbol(entry.value)))
          entry.key: entry.value,
    };
    if (live.isEmpty) return none;
    final uses = demands ?? AssetDemands();
    final loader = _AssetLoader(target.system == .macos, literal);
    final helpers = _helpers(loader, live, uses);
    final arities = signatures == null
        ? null
        : {...signatures!, ..._loaderCalls};
    for (final body in helpers) {
      if (arities != null) verifyLir(body, arities);
      code.fragments.add(compile(body));
    }
    return (storage: loader.storage, index: loader.index);
  }

  List<LirFunction> _helpers(
    _AssetLoader loader,
    Map<_Request, Declaration> live,
    AssetDemands uses,
  ) {
    final opens = <String, Declaration>{};
    Declaration open(String id) => opens.putIfAbsent(id, () => request(id));
    final helpers = <LirFunction>[];
    for (final MapEntry(key: (:id, :symbol), :value) in live.entries) {
      if (symbol != null) {
        uses.ids.add(id!);
        final supply = uses.supplies[id] ?? const InProcess();
        loader.storage[_slot(value)] = 8;
        final acquire = supply is InProcess ? null : open(id);
        helpers.add(loader.bind(value, id, symbol, supply, acquire));
      } else if (id != null) {
        uses.libraries.add(id);
        open(id);
      } else {
        uses.anyId = true;
        helpers.add(loader.select(value, uses.supplies, open));
      }
    }
    for (final MapEntry(:key, :value) in opens.entries) {
      helpers.add(loader.open(value, key, uses.supplies[key]));
    }
    if (loader.paths.isNotEmpty || loader.storage.containsKey(_assetPaths)) {
      helpers.add(loader.locate());
    }
    if (loader.directoryWriter case final directory?) helpers.add(directory);
    return helpers;
  }
}

const _assetPath = (library: 'dartc:asset', name: 'path');
const _darwinPath = (library: 'dartc:asset', name: 'directory');
const _imageInfo = (library: 'libc', name: 'dladdr');
const _readLink = (library: 'libc', name: 'readlink');
const _lastSlash = (library: 'libc', name: 'strrchr');
const _resizePath = (library: 'libc', name: 'realloc');
const _copyPath = (library: 'libc', name: 'memcpy');
const _compareId = (library: 'libc', name: 'strcmp');
const _textLength = (library: 'libc', name: 'strlen');
const _loadError = (library: 'libc', name: 'dlerror');
const _writeError = (library: 'libc', name: 'write');
const _linuxErrno = (library: 'libc', name: '__errno_location');
const _systemError = (library: 'libc', name: 'strerror');

typedef _Description = void Function(WordBlock, String);

String _placement(CodeSupply supply) => switch (supply) {
  LibraryFile(:final name) => 'placed at lib/$name',
  SystemLibrary(:final name) => 'from the system library $name',
  InProcess() => 'from the process',
};

String _loadMessage(String id, CodeSupply supply) =>
    "Couldn't load asset $id, ${_placement(supply)}";

const _loaderCalls = {
  _assetPath: 3,
  _darwinPath: 2,
  _imageInfo: 2,
  _readLink: 3,
  _lastSlash: 2,
  _resizePath: 2,
  _copyPath: 3,
  _compareId: 2,
  _textLength: 1,
  _loadError: 0,
  _writeError: 3,
  _linuxErrno: 0,
  _systemError: 1,
};

/// A closed command has one owner. Foreign effects and all accesses to
/// these slots are on that thread. No address here points into a Dart heap.
final class _AssetLoader(
  final bool macos,
  final String Function(StringData) literal,
) {
  final storage = <String, int>{};
  final paths = <String, String>{};
  Uint8List? index;
  LirFunction? directoryWriter;

  ValueId _name(WordBlock b, String text) =>
      b.add(DataAddress(literal((text: text, cString: true))));

  // dyld expands this token against the main executable, even when
  // a symlink was used to launch it.
  String get _root => macos ? '@executable_path/' : '';

  ValueId _pathSlot(WordBlock b, String name) {
    final slot = paths.putIfAbsent(name, () => 'dartc.path.${paths.length}');
    storage[slot] = 8;
    return b.add(DataAddress(slot));
  }

  /// The library stays resident for bound functions. Each independently
  /// closable codeAsset object acquires its own loader reference instead.
  LirFunction bind(
    Declaration d,
    String id,
    String symbol,
    CodeSupply supply,
    Declaration? open,
  ) {
    final f = WordBuilder(d), start = f.block(1);
    final report = start.parameters.single;
    final name = _name(start, symbol);
    final process = f.block(),
        done = f.block(1),
        missing = f.block()..cold = true;
    final failed = f.block()..cold = true;
    final zero = start.number(0);
    if (open != null) {
      final slot = '${_serviceSymbol(open)}.handle';
      storage[slot] = 8;
      final area = start.add(DataAddress(slot));
      final handle = start.add(LoadWord(area, .word));
      final acquire = f.block(), ready = f.block(1);
      start.end = Branch(handle, ready.edge([handle]), acquire.edge());
      final fresh = acquire.add(CallDirect(open, [report]));
      acquire.add(StoreWord(area, fresh, .word));
      acquire.end = Branch(fresh, ready.edge([fresh]), failed.edge());
      final address = ready.add(
        CallDirect(findSymbol, [ready.parameters.single, name]),
      );
      ready.end = Branch(address, done.edge([address]), process.edge());
    } else {
      start.end = Jump(process.edge());
    }
    // Native documents process resolution after a symbol miss. Failure
    // to load an explicit placement never takes this edge. Look only in
    // the current global scope, without adding any libraries to it.
    final global = process.number(macos ? -2 : 0); // RTLD_DEFAULT
    final address = process.add(CallDirect(findSymbol, [global, name]));
    process.end = Branch(address, done.edge([address]), missing.edge());
    // A file has already been located and opened on this edge. Report
    // the path actually used, even if the program has moved since then.
    final path = switch (supply) {
      LibraryFile(:final name) when macos => _name(
        missing,
        '${_root}lib/$name',
      ),
      LibraryFile(:final name) => missing.add(
        LoadWord(_pathSlot(missing, name), .word),
      ),
      SystemLibrary(:final name) => _name(missing, name),
      InProcess() => null,
    };
    final message =
        "Couldn't resolve $symbol for asset $id, ${_placement(supply)}";
    _failure(
      f,
      missing,
      failed,
      report,
      (b, end) => _text(b, '$message$end'),
      path: path,
      bundleFlag: macos && supply is LibraryFile ? missing.number(1) : null,
    );
    failed.end = Return(zero);
    done.end = Return(done.parameters.single);
    return f.finish();
  }

  LirFunction open(Declaration d, String id, CodeSupply? supply) {
    final f = WordBuilder(d), start = f.block(1);
    final report = start.parameters.single;
    if (supply == null) {
      _missing(f, start, report, _name(start, id));
      return f.finish();
    }
    final failed = f.block()..cold = true;
    failed.end = Return(start.number(0));
    var load = start;
    final ValueId? path;
    final message = _loadMessage(id, supply);
    void describe(WordBlock b, String end) => _text(b, '$message$end');
    switch (supply) {
      case LibraryFile(:final name) when macos:
        path = _name(start, '${_root}lib/$name');
      case LibraryFile(:final name):
        final file = 'lib/$name';
        final location = _pathSlot(start, name);
        load = _bundled(
          f,
          start,
          failed,
          report,
          location,
          describe,
          (b) => (_name(b, file), b.number(utf8.encode(file).length + 1)),
        );
        path = load.parameters.single;
      case SystemLibrary(:final name):
        path = _name(start, name);
      case InProcess():
        path = null;
    }
    return _load(
      f,
      load,
      failed,
      report,
      path,
      describe,
      bundleFlag: macos && supply is LibraryFile ? start.number(1) : null,
    );
  }

  WordBlock _bundled(
    WordBuilder f,
    WordBlock start,
    WordBlock failed,
    ValueId report,
    ValueId location,
    _Description describe,
    (ValueId, ValueId) Function(WordBlock) suffix,
  ) {
    final cached = start.add(LoadWord(location, .word));
    final locate = f.block();
    final error = f.block()..cold = true;
    final load = f.block(1);
    start.end = Branch(cached, load.edge([cached]), locate.edge());
    final (name, size) = suffix(locate);
    final full = locate.add(CallDirect(_assetPath, [location, name, size]));
    locate.end = Branch(full, load.edge([full]), error.edge());
    _failure(f, error, failed, report, describe, directory: true);
    return load;
  }

  LirFunction _load(
    WordBuilder f,
    WordBlock load,
    WordBlock failed,
    ValueId report,
    ValueId? path,
    _Description describe, {
    bool mayBeProcess = false,
    ValueId? bundleFlag,
  }) {
    // RTLD_LAZY | RTLD_LOCAL. The native loader owns reference counts.
    final handle = load.add(
      CallDirect(openLibrary, [
        path ?? load.number(0),
        load.number(macos ? 5 : 1),
      ]),
    );
    final done = f.block(), error = f.block()..cold = true;
    load.end = Branch(handle, done.edge(), error.edge());
    done.end = Return(handle);
    _failure(
      f,
      error,
      failed,
      report,
      describe,
      bundleFlag: bundleFlag,
      path: mayBeProcess && path != null
          ? error.add(SelectI64(path, path, _name(error, 'process')))
          : path,
    );
    return f.finish();
  }

  void _missing(WordBuilder f, WordBlock start, ValueId report, ValueId id) {
    final message = f.block()..cold = true;
    final failed = f.block()..cold = true;
    start.end = Branch(report, message.edge(), failed.edge());
    _text(message, "No asset with id '");
    _write(message, id);
    _text(message, "' found.\n");
    message.end = Jump(failed.edge());
    failed.end = Return(failed.number(0));
  }

  void _failure(
    WordBuilder f,
    WordBlock start,
    WordBlock failed,
    ValueId report,
    _Description describe, {
    ValueId? path,
    ValueId? bundleFlag,
    bool directory = false,
  }) {
    final b = f.block()..cold = true;
    start.end = Branch(report, b.edge(), failed.edge());
    final ValueId cause;
    if (directory) {
      final errno = b.add(CallDirect(_linuxErrno, []));
      cause = b.add(
        CallDirect(_systemError, [b.add(LoadWord(errno, .word32))]),
      );
    } else {
      cause = b.add(CallDirect(_loadError, []));
    }
    describe(b, path == null ? ': ' : ' (');
    if (path != null) {
      if (bundleFlag != null) {
        directoryWriter ??= _directory();
        path = b.add(CallDirect(_darwinPath, [path, bundleFlag]));
      }
      _write(b, path);
      _text(b, '): ');
    }
    _write(b, b.add(SelectI64(cause, cause, _name(b, 'no address'))));
    _text(b, '\n');
    b.end = Jump(failed.edge());
  }

  void _text(WordBlock b, String text) =>
      _write(b, _name(b, text), b.number(utf8.encode(text).length));

  void _write(WordBlock b, ValueId text, [ValueId? length]) {
    final n = length ?? b.add(CallDirect(_textLength, [text]));
    b.add(CallDirect(_writeError, [b.number(2), text, n]));
  }

  /// Print the directory only on failure and return the remaining name.
  /// All bundle tokens are constants in the executable. Darwin's Dl_info
  /// (dlfcn.h) has four pointer fields, the image path comes first.
  LirFunction _directory() {
    final f = WordBuilder(_darwinPath), start = f.block(2);
    final [path, bundled] = start.parameters;
    final file = f.block(), other = f.block();
    start.end = Branch(bundled, file.edge(), other.edge());
    other.end = Return(path);
    final info = file.add(StackSpace(32));
    file.add(CallDirect(_imageInfo, [path, info]));
    final image = file.add(LoadWord(info, .word));
    final slash = file.add(CallDirect(_lastSlash, [image, file.number(47)]));
    _write(file, image, file.offset(file.add(SubI64(slash, image)), 1));
    file.end = Return(file.offset(path, _root.length));
    return f.finish();
  }

  /// Linux resolves the executable name before loading the library.
  /// Store the path only after all bytes, including the NUL, are in place.
  LirFunction locate() {
    final f = WordBuilder(_assetPath), start = f.block(3);
    final [slot, suffix, size] = start.parameters;
    final failed = f.block()..cold = true;
    final zero = start.number(0);
    failed.end = Return(zero);
    final (join, real) = _linuxExecutable(f, start, failed);
    final slash = join.add(CallDirect(_lastSlash, [real, join.number(47)]));
    final prefix = join.offset(join.add(SubI64(slash, real)), 1);
    final bytes = join.add(AddI64(prefix, size));
    final result = join.add(CallDirect(_resizePath, [real, bytes]));
    final copy = f.block(), release = f.block()..cold = true;
    join.end = Branch(result, copy.edge(), release.edge());
    release.add(CallDirect(nativeFree, [real]));
    release.end = Jump(failed.edge());
    final tail = copy.add(AddI64(result, prefix));
    copy.add(CallDirect(_copyPath, [tail, suffix, size]));
    copy.add(StoreWord(slot, result, .word));
    copy.end = Return(result);
    return f.finish();
  }

  /// /proc/self/exe already names the actual executable. readlink does
  /// not terminate the string. A full buffer may be a truncated prefix,
  /// so grow until it fits or the host refuses the allocation or read.
  (WordBlock, ValueId) _linuxExecutable(
    WordBuilder f,
    WordBlock start,
    WordBlock failed,
  ) {
    const pathMax = 4096; // Linux <linux/limits.h>.
    final source = _name(start, '/proc/self/exe');
    final zero = start.number(0);
    final allocate = f.block(1), read = f.block(), check = f.block();
    final release = f.block()..cold = true;
    final grow = f.block()..cold = true;
    final ready = f.block();
    start.end = Jump(allocate.edge([start.number(pathMax)]));
    final size = allocate.parameters.single;
    final path = allocate.add(CallDirect(nativeAllocate, [size]));
    allocate.end = Branch(path, read.edge(), failed.edge());
    final n = read.add(CallDirect(_readLink, [source, path, size]));
    read.end = Branch(
      read.add(SignedLessI64(n, zero)),
      release.edge(),
      check.edge(),
    );
    release.add(CallDirect(nativeFree, [path]));
    release.end = Jump(failed.edge());
    check.end = Branch(
      check.add(UnsignedLessI64(n, size)),
      ready.edge(),
      grow.edge(),
    );
    grow.add(CallDirect(nativeFree, [path]));
    grow.end = Jump(allocate.edge([grow.add(AddI64(size, size))]));
    ready.add(StoreWord(ready.add(AddI64(path, n)), zero, .byte));
    return (ready, path);
  }
}
