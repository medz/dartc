part of '../dartc_driver.dart';

const _assetPath = (library: 'dartc:asset', name: 'path');
const _executablePath = (library: 'libc', name: '_NSGetExecutablePath');
const _readLink = (library: 'libc', name: 'readlink');
const _canonical = (library: 'libc', name: 'realpath');
const _lastSlash = (library: 'libc', name: 'strrchr');
const _resizePath = (library: 'libc', name: 'realloc');
const _copyPath = (library: 'libc', name: 'memcpy');
const _compareId = (library: 'libc', name: 'strcmp');
const _textLength = (library: 'libc', name: 'strlen');
const _loadError = (library: 'libc', name: 'dlerror');
const _writeError = (library: 'libc', name: 'write');
const _darwinErrno = (library: 'libc', name: '__error');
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
  _executablePath: 2,
  _readLink: 3,
  _canonical: 2,
  _lastSlash: 2,
  _resizePath: 2,
  _copyPath: 3,
  _compareId: 2,
  _textLength: 1,
  _loadError: 0,
  _writeError: 3,
  _darwinErrno: 0,
  _linuxErrno: 0,
  _systemError: 1,
};

/// A closed command has one owner. Foreign effects and all accesses to
/// these slots are on that thread. No address here points into a Dart heap.
final class _AssetLoader(
  final bool macos,
  final String Function(String) literal,
) {
  final storage = <String, int>{};
  final paths = <String, String>{};
  Uint8List? index;
  bool opensProcess = false;

  ValueId _name(WordBlock b, String text) =>
      b.offset(b.add(DataAddress(literal('$text\x00'))), 8);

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
    // to load an explicit placement never takes this edge. Even an
    // exclusively named supply can therefore observe the global symbols.
    opensProcess = true;
    final global = process.number(macos ? -2 : 0); // RTLD_DEFAULT
    final address = process.add(CallDirect(findSymbol, [global, name]));
    process.end = Branch(address, done.edge([address]), missing.edge());
    // A file has already been located and opened on this edge. Report
    // the path actually used, even if the program has moved since then.
    final path = switch (supply) {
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
        opensProcess = true;
        path = null;
    }
    return _load(f, load, failed, report, path, describe);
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
    bool directory = false,
  }) {
    final b = f.block()..cold = true;
    start.end = Branch(report, b.edge(), failed.edge());
    final ValueId cause;
    if (directory) {
      final errno = b.add(CallDirect(macos ? _darwinErrno : _linuxErrno, []));
      cause = b.add(
        CallDirect(_systemError, [b.add(LoadWord(errno, .word32))]),
      );
    } else {
      cause = b.add(CallDirect(_loadError, []));
    }
    describe(b, path == null ? ': ' : ' (');
    if (path != null) {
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

  /// Resolve links before replacing the executable name. Both paths give
  /// us an owned, absolute name independent of the working directory.
  /// Store the path only after all bytes, including the NUL, are in place.
  LirFunction locate() {
    final f = WordBuilder(_assetPath), start = f.block(3);
    final [slot, suffix, size] = start.parameters;
    final failed = f.block()..cold = true;
    final zero = start.number(0);
    failed.end = Return(zero);
    final (b, real) = macos
        ? _darwinExecutable(f, start, failed)
        : _linuxExecutable(f, start, failed);
    final join = f.block();
    b.end = Branch(real, join.edge(), failed.edge());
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

  (WordBlock, ValueId) _darwinExecutable(
    WordBuilder f,
    WordBlock start,
    WordBlock failed,
  ) {
    final size = start.add(StackSpace(4));
    final zero = start.number(0);
    start.add(StoreWord(size, zero, .word32));
    start.add(CallDirect(_executablePath, [zero, size]));
    final length = start.add(LoadWord(size, .word32));
    final path = start.add(CallDirect(nativeAllocate, [length]));
    final read = f.block();
    start.end = Branch(path, read.edge(), failed.edge());
    final status = read.add(CallDirect(_executablePath, [path, size]));
    final release = f.block()..cold = true;
    final ready = f.block();
    read.end = Branch(
      read.add(ZeroExtendI32(status)),
      release.edge(),
      ready.edge(),
    );
    release.add(CallDirect(nativeFree, [path]));
    release.end = Jump(failed.edge());
    final real = ready.add(CallDirect(_canonical, [path, zero]));
    ready.add(CallDirect(nativeFree, [path]));
    return (ready, real);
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
