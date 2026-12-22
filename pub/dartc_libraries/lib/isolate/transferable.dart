part of 'internal.dart';

/// Bytes that move to another isolate without a copy.
abstract final class TransferableTypedData {
  factory TransferableTypedData.fromList(List<TypedData> list) =
      _Transferable.of;

  ByteBuffer materialize();
}

/// The [_length] bytes at [_address], outside of every heap. They belong to the
/// one object whose ticket is in the word at [_owner]. A message takes the next
/// ticket with it.
final class _Transferable._(
  final int _address,
  final int _length,
  final int _owner,

  /// The copier of messages finds this by its place among the fields.
  final int _ticket,
) implements TransferableTypedData {
  static const _spent = -1;

  /// The class of these objects, once there is one.
  static var tag = -1;

  factory of(List<TypedData> list) {
    var length = 0;
    for (final data in list) {
      length += data.lengthInBytes;
    }
    final address = mapMemory(length + 1);
    final target = Bytes.at(address, length);
    var at = 0;
    for (final data in list) {
      final count = data.lengthInBytes;
      target.copy(at, bytesOf(data.buffer), data.offsetInBytes, count);
      at += count;
    }
    final result = _Transferable._(address, length, keepMemory(8), 0);
    tag = classTag(result);
    return result;
  }

  /// Gives the bytes of [ticket] to [next]. False if another one has them.
  static bool pass(int owner, int ticket, int next) =>
      compareExchange(owner, ticket, next) == ticket;

  @override
  ByteBuffer materialize() {
    if (!pass(_owner, _ticket, _spent)) throw _gone();
    final bytes = Bytes(_length)
      ..copy(0, Bytes.at(_address, _length), 0, _length);
    unmapMemory(_address, _length + 1);
    return bufferOf(bytes);
  }

  static Error _gone() =>
      ArgumentError('The bytes were transferred or materialized before.');
}
