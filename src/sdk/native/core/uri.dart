import 'dart:_heap/objects.dart' show currentUri;
import 'dart:ffi' show Int64, Native, Void;

@Native<Int64 Function(Int64, Int64)>(symbol: 'getcwd')
external int _workingDirectory(int buffer, int size);

@Native<Void Function(Int64)>(symbol: 'free')
external void _free(int address);

/// The directory that paths start at. This is for programs that do not reach
/// `dart:io`, whose overrides can give another.
Uri _workingUri() {
  // Given no buffer, the system allocates one as long as the path needs.
  final address = _workingDirectory(0, 0);
  if (address == 0) {
    throw StateError('The current directory is not available.');
  }
  final path = _decode(address);
  _free(address);
  return Uri.directory(path);
}

@patch
class Uri {
  @patch
  static Uri get base => currentUri() as Uri;
}
