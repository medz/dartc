import 'dart:typed_data';

/// The Dart VM, or an older compiler, cannot copy objects to a file.
void writeSnapshot(Object root, void Function(Uint8List) write) =>
    throw UnsupportedError('Snapshots');

Object? readSnapshot(int length, void Function(Uint8List) readInto) =>
    throw UnsupportedError('Snapshots');
