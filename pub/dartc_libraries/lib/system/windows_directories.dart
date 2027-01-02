part of 'system.dart';

int _removeWindowsFile(Bytes path) {
  const isReadOnly = 1;
  const isDirectory = 0x10;
  const isLink = 0x400;
  final name = _widePath(path);
  final attributes = _fileAttributes(addressIn(name));
  // Git leaves such files, which other systems let their owner delete.
  if (attributes != 0xffffffff && attributes & isReadOnly != 0) {
    _setFileAttributes(addressIn(name), attributes ^ isReadOnly);
  }
  // A link to a directory counts as one.
  const linkToDirectory = isDirectory | isLink;
  return _called(
    attributes != 0xffffffff && attributes & linkToDirectory == linkToDirectory
        ? _removeDirectory(addressIn(name))
        : _deleteFile(addressIn(name)),
  );
}

int _renameWindowsFile(Bytes from, Bytes to) {
  const replaces = 1;
  final (source, target) = (_widePath(from), _widePath(to));
  return _called(_moveFile(addressIn(source), addressIn(target), replaces));
}

/// The link gets the type of what is at [target] by now.
int _makeWindowsLink(Bytes path, Bytes target) {
  const toDirectory = 1;
  const evenAsUser = 2;
  final text = textOf(target, 0, target.length - 1);
  final isComplete =
      text.startsWith(r'\') ||
      text.startsWith('/') ||
      text.length > 1 && text[1] == ':';
  final link = textOf(path, 0, path.length - 1);
  final end = max(link.lastIndexOf('/'), link.lastIndexOf(r'\')) + 1;
  final place = isComplete ? text : link.substring(0, end) + text;
  final status = FileStatus.ofPath(toCString(place), followsLinks: true);
  // Only one with a drive or a share may have slashes.
  final (name, goal) = (
    _widePath(path),
    _wide(toCString(text.replaceAll('/', r'\'))),
  );
  final result = _createLink(
    addressIn(name),
    addressIn(goal),
    evenAsUser | (status?.kind == .directory ? toDirectory : 0),
  );
  return _called(result);
}

(Bytes, int) _readWindowsLink(Bytes path) {
  final file = _openPlace(path, 0, followsLinks: false);
  if (file < 0) return (path, file);
  const readsPoint = 0x900a8;
  // The most that Windows keeps for a link.
  final data = Bytes(16384);
  final done = Bytes(4);
  final result = _called(
    _controlDevice(
      file,
      readsPoint,
      0,
      0,
      addressIn(data),
      data.length,
      addressIn(done),
      0,
    ),
  );
  closeFile(file);
  if (result < 0) return (path, result);
  // The texts follow a header. That of a symbolic link has flags too.
  const symbolic = 0xa000000c;
  final texts = data.getUint32(0) == symbolic ? 20 : 16;
  final target = _narrow(
    data,
    texts + data.getUint16(12),
    data.getUint16(14) >> 1,
  );
  return (target, target.length);
}

(Bytes, int) _resolveWindowsPath(Bytes path) {
  final file = _openPlace(path, 0);
  if (file < 0) return (path, file);
  final (full, length) = _askText(
    (place, size) => _finalPath(file, place, size, 0),
  );
  closeFile(file);
  if (length < 0) return (path, length);
  // It starts with `\\?\`, and that of a share goes on with `UNC\`.
  const letterU = 0x55;
  final text = full.getUint16(8) == letterU && full.getUint16(14) == 0x5c
      ? '\\\\${_wideText(full, 16, length - 8)}'
      : _wideText(full, 8, length - 4);
  final bytes = toCString(text);
  return (bytes, bytes.length - 1);
}

/// The names in a directory. A `WIN32_FIND_DATAW` has the attributes first, the
/// kind of a link and then the name.
final class _WindowsReader._(final int _search, final Bytes _found)
    implements DirectoryReader {
  static (DirectoryReader?, int) open(Bytes path) {
    final text = textOf(path, 0, path.length - 1);
    final ends = text.endsWith('/') || text.endsWith(r'\');
    final pattern = _widePath(toCString(ends ? '$text*' : '$text\\*'));
    final found = Bytes(592);
    final search = _findFirst(addressIn(pattern), addressIn(found));
    return search == -1
        ? (null, -_failureCode())
        : (_WindowsReader._(search, found), 0);
  }

  var _isTaken = false;

  @override
  FileKind? kind;

  @override
  Bytes? readName() {
    const name = 44;
    while (true) {
      if (_isTaken && _findNext(_search, addressIn(_found)) == 0) return null;
      _isTaken = true;
      final length = _wideLength(_found, name);
      const dot = 0x2e;
      if (length <= 2 &&
          _found.getUint16(name) == dot &&
          _found.getUint16(name + 2 * length - 2) == dot) {
        continue;
      }
      final attributes = _found.getUint32(0);
      kind = attributes & 0x400 != 0
          ? null
          : attributes & 0x10 != 0
          ? .directory
          : .file;
      return _narrow(_found, name, length);
    }
  }

  @override
  void close() => _findClose(_search);
}
