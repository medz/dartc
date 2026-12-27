/// How secrets go.
library;

import 'dart:typed_data';

/// Overwrites all of [data], such as a key that nobody needs any more.
void wipe(TypedData data) {
  final bytes = Uint8List.sublistView(data);
  bytes.fillRange(0, bytes.length, 0);
}
