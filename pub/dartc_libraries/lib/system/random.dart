part of 'system.dart';

/// Fills [bytes] with random bits for cryptography. False if the system has no
/// source of them.
bool fillRandom(Bytes bytes) {
  if (isWindows) {
    const ofSystem = 2;
    return _generateRandom(0, addressOf(bytes), bytes.length, ofSystem) >= 0;
  }
  // Both systems give at least this many at once, or none.
  const most = 256;
  for (var at = 0; at < bytes.length;) {
    final left = bytes.length - at;
    final count = left < most ? left : most;
    final result = isDarwin
        ? _checked(_getentropy(addressOf(bytes) + at, count))
        : systemCall(_Call.getRandom, addressOf(bytes) + at, count);
    if (result == -ErrorCode.interrupted) continue;
    if (result < 0) return false;
    at += isDarwin ? count : result;
  }
  return true;
}
