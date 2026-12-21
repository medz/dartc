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
    return callFrameBounds(
      _helpers(
        loader,
        Map.of(_resolvers),
        AssetDemands(),
        assets?.suppliesFor(target.label) ?? const {},
      ),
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
    final helpers = _helpers(
      loader,
      live,
      uses,
      uses.suppliesFor(target.label),
    );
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
    Map<String, CodeSupply> supplies,
  ) {
    final opens = <String, Declaration>{};
    Declaration open(String id) => opens.putIfAbsent(id, () => request(id));
    final helpers = <LirFunction>[];
    for (final MapEntry(key: (:id, :symbol), :value) in live.entries) {
      if (symbol != null) {
        uses.ids.add(id!);
        final supply = supplies[id] ?? const InProcess();
        loader.storage[_slot(value)] = 8;
        final acquire = supply is InProcess ? null : open(id);
        helpers.add(loader.bind(value, id, symbol, supply, acquire));
      } else if (id != null) {
        uses.libraries.add(id);
        open(id);
      } else {
        uses.anyId = true;
        helpers.add(loader.select(value, supplies, open));
      }
    }
    for (final MapEntry(:key, :value) in opens.entries) {
      helpers.add(loader.open(value, key, supplies[key]));
    }
    if (loader.directoryWriter case final directory?) helpers.add(directory);
    return helpers;
  }
}

const _bundleDirectory = (library: 'dartc:asset', name: 'directory');
const _imageInfo = (library: 'libc', name: 'dladdr');
const _readLink = (library: 'libc', name: 'readlink');
const _lastSlash = (library: 'libc', name: 'strrchr');
const _compareId = (library: 'libc', name: 'strcmp');
const _textLength = (library: 'libc', name: 'strlen');
const _loadError = (library: 'libc', name: 'dlerror');
const _writeError = (library: 'libc', name: 'write');

typedef _Description = void Function(WordBlock, String);

String? _lookupName(CodeSupply supply, String root) => switch (supply) {
  LibraryFile(:final name) => '${root}lib/$name',
  SystemLibrary(:final name) => name,
  InProcess() => null,
};

String _placement(CodeSupply supply) => switch (supply) {
  LibraryFile(:final name) => 'placed at lib/$name',
  SystemLibrary(:final name) => 'from the system library $name',
  InProcess() => 'from the process',
};

String _loadMessage(String id, CodeSupply supply) =>
    "Couldn't load asset $id, ${_placement(supply)}";

const _loaderCalls = {
  _bundleDirectory: 2,
  _imageInfo: 2,
  _readLink: 3,
  _lastSlash: 2,
  _compareId: 2,
  _textLength: 1,
  _loadError: 0,
  _writeError: 3,
};

/// A closed command has one owner. Foreign effects and all accesses to
/// these slots are on that thread. No address here points into a Dart heap.
final class _AssetLoader(
  final bool macos,
  final String Function(StringData) literal,
) {
  final storage = <String, int>{};
  Uint8List? index;
  LirFunction? directoryWriter;

  ValueId _name(WordBlock b, String text) =>
      b.add(DataAddress(literal((text: text, cString: true))));

  // Let the loader substitute the executable directory once. Passing the
  // expanded path back to dlopen would reinterpret parts of a Linux
  // directory name as tokens (ELF gABI 8.4.1 and ld.so(8)).
  // dyld also compares the argument with the install names of other
  // images. None of them has this spelling.
  String get _root => macos ? '@executable_path/./' : r'$ORIGIN/';

  ValueId? _path(WordBlock block, CodeSupply supply) {
    final name = _lookupName(supply, _root);
    return name == null ? null : _name(block, name);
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
    final message =
        "Couldn't resolve $symbol for asset $id, ${_placement(supply)}";
    _failure(
      f,
      missing,
      failed,
      report,
      (b, end) => _text(b, '$message$end'),
      path: _path(missing, supply),
      bundleFlag: supply is LibraryFile ? (b) => b.number(1) : null,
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
    final message = _loadMessage(id, supply);
    return _load(
      f,
      start,
      failed,
      report,
      _path(start, supply),
      (b, end) => _text(b, '$message$end'),
      bundleFlag: supply is LibraryFile ? (b) => b.number(1) : null,
    );
  }

  LirFunction _load(
    WordBuilder f,
    WordBlock load,
    WordBlock failed,
    ValueId report,
    ValueId? path,
    _Description describe, {
    ValueId? display,
    ValueId Function(WordBlock)? bundleFlag,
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
      path: display ?? path,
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
    ValueId Function(WordBlock)? bundleFlag,
  }) {
    final b = f.block()..cold = true;
    start.end = Branch(report, b.edge(), failed.edge());
    final cause = b.add(CallDirect(_loadError, []));
    describe(b, path == null ? ': ' : ' (');
    if (path != null) {
      if (bundleFlag != null) {
        directoryWriter ??= _directory();
        path = b.add(CallDirect(_bundleDirectory, [path, bundleFlag(b)]));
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
    final f = WordBuilder(_bundleDirectory), start = f.block(2);
    final [path, bundled] = start.parameters;
    final file = f.block(), other = f.block();
    start.end = Branch(bundled, file.edge(), other.edge());
    other.end = Return(path);
    final WordBlock write;
    final ValueId image;
    if (macos) {
      final info = file.add(StackSpace(32));
      file.add(CallDirect(_imageInfo, [path, info]));
      image = file.add(LoadWord(info, .word));
      write = file;
    } else {
      // If /proc is unavailable, keep the loader spelling and its cause.
      (write, image) = _linuxExecutable(f, file, other);
    }
    final slash = write.add(CallDirect(_lastSlash, [image, write.number(47)]));
    _write(write, image, write.offset(write.add(SubI64(slash, image)), 1));
    if (!macos) write.add(CallDirect(nativeFree, [image]));
    write.end = Return(write.offset(path, _root.length));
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
