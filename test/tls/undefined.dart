import 'dart:ffi';
import 'dart:typed_data';

import '../../pub/tls/test/support/constant_time.dart' as constant_time;

@Native<Void Function(Pointer<Uint8>, Int64)>(assetId: 'secrets', isLeaf: true)
external void hide(Pointer<Uint8> bytes, int length);

@Native<Pointer<Uint8> Function(Size)>(isLeaf: true)
external Pointer<Uint8> malloc(int length);

/// Uses a secret that valgrind knows, as `constant_time.dart` does, and drops
/// the result.
void main(List<String> arguments) {
  final bytes = malloc(32), secret = bytes.asTypedList(32);
  secret.fillRange(0, 32, 7);
  hide(bytes, 32);
  constant_time.uses[arguments.single]!(Uint8List.fromList(secret));
}
