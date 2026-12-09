import 'dart:_heap/objects.dart' show currentUri, dataAddress;
import 'dart:_internal' show reachabilityFence;
import 'dart:ffi' show Int64, Native;
import 'dart:typed_data' show Uint8List;

@Native<Int64 Function(Int64, Int64)>(symbol: 'getcwd')
external int _workingDirectory(int buffer, int size);

/// The directory that paths start at. This is for programs that do not reach
/// `dart:io`, whose overrides can give another.
Uri _workingUri() {
  final bytes = Uint8List(4096);
  final address = dataAddress(bytes);
  if (_workingDirectory(address, bytes.length) == 0) {
    throw StateError('The current directory is not available.');
  }
  final path = _decode(address);
  reachabilityFence(bytes);
  return Uri.directory(path);
}

@patch
class Uri {
  @patch
  static Uri get base => currentUri() as Uri;
}
