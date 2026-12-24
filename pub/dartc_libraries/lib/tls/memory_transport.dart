part of 'tls.dart';

/// The connection below TLS for a library that asks for its bytes and gives
/// its records itself, while one of its functions runs.
final class _MemoryTransport() {
  /// What came, of which the library took the first [_at] bytes of the first.
  final _input = <Uint8List>[];
  var _at = 0;

  /// How many bytes of the input are left.
  int get available => _available;
  var _available = 0;

  /// Whether nothing more comes.
  var isOver = false;

  /// The records, which are the first [_size] bytes of this.
  var _output = _none;
  var _size = 0;

  static final _none = Bytes(0);

  /// What the library encrypts, which its address alone would not keep alive.
  Uint8List? _plain;

  void receive(Uint8List data) {
    if (data.isEmpty) return;
    _input.add(data);
    _available += data.length;
  }

  /// The byte of the input that comes after [index] others.
  int operator [](int index) {
    var part = 0, at = _at + index;
    while (at >= _input[part].length) {
      at -= _input[part++].length;
    }
    return _input[part][at];
  }

  /// Moves as many of the [wanted] bytes to [address] as there are, and gives
  /// their number.
  int give(int address, int wanted) {
    final target = Bytes.at(address, wanted);
    var done = 0;
    while (done < wanted && _available > 0) {
      final first = _input.first;
      final rest = first.length - _at;
      final count = rest < wanted - done ? rest : wanted - done;
      target.copy(done, bytesOf(first), first.offsetInBytes + _at, count);
      done += count;
      _at += count;
      _available -= count;
      if (_at < first.length) break;
      _input.removeAt(0);
      _at = 0;
    }
    return done;
  }

  /// Has [encrypt] write [data].
  int write(Uint8List data, int Function(int address, int size) encrypt) {
    _plain = data;
    final result = encrypt(startOf(data), data.length);
    _plain = null;
    return result;
  }

  /// Makes room for [size] bytes, and for all records of what is encrypted.
  void _reserve(int size) {
    if (_size + size <= _output.length) return;
    const mostPlain = 1 << 14;
    // The head, the tag and what fills a block.
    const mostAdded = 128;
    final plain = _plain?.length ?? 0;
    final added = (plain ~/ mostPlain + 1) * mostAdded;
    _output = Bytes.unset(_size + max(size, plain + added))
      ..copy(0, _output, 0, _size);
  }

  /// Takes a record, or a part of one, from the library.
  void take(int address, int size) {
    _reserve(size);
    _output.copy(_size, Bytes.at(address, size), 0, size);
    _size += size;
  }

  Uint8List? takeOutput() {
    if (_size == 0) return null;
    final result = listOf(_output, _size) as Uint8List;
    _output = _none;
    _size = 0;
    return result;
  }
}

/// Where a library decrypts to. Most records are short, or fill it.
var _room = Bytes.unset(1 << 14);

/// What [decrypt] writes to an address, up to a size and up to [most] bytes. It
/// gives how many it wrote. Null if there were none.
Uint8List? _decrypted(int most, int Function(int address, int size) decrypt) {
  final room = _room, size = room.length;
  final length = decrypt(addressOf(room), most < size ? most : size);
  if (length <= 0) return null;
  if (length < size) return bytesAt(addressOf(room), length);
  _room = Bytes.unset(size);
  return listOf(room, size) as Uint8List;
}
