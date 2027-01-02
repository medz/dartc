part of '../dartc_windows.dart';

/// The places of an image whose addresses the system changes with its base.
final class _Places({
  required super.text,
  required super.constants,
  required super.objects,
  required super.data,
  required final int _base,

  /// The address of each, in order, and where the file has its entry in the
  /// table.
  required final Int64List _filled,
  required final Int64List _entries,
}) extends LinkedPlaces {
  factory of(_PeImage image) {
    LinkedPlace place(_Section section, String part, int bytes) =>
        (address: section[part], offset: section.offsetOf(part), bytes: bytes);
    final _PeImage(:code, _places: filled) = image;
    final entries = Int64List(filled.length);
    var at = filled.isEmpty ? 0 : image._relocations.fileAt, page = -1;
    for (final (i, address) in filled.indexed) {
      if (address & -_pageBytes != page) {
        // Each block starts at a whole word with its page and size.
        at = aligned(at, 4) + 8;
        page = address & -_pageBytes;
      }
      entries[i] = at;
      at += 2;
    }
    return _Places(
      text: place(image._text, 'text', code.text.bytes.length),
      constants: place(
        image._constants,
        'constants',
        code.constants.bytes.length,
      ),
      objects: place(image._constants, 'objects', code.readOnly.bytes.length),
      data: place(image._data, 'data', image._backedBytes),
      base: image._base,
      filled: .fromList(filled),
      entries: entries,
    );
  }

  @override
  void setAddress(ByteData words, int address, int target) =>
      words.setUint64(offsetOf(address), _base + target, .little);

  @override
  void markAddresses(ByteData words, int start, int bytes, Set<int> wanted) {
    final end = firstFrom(_filled, start + bytes);
    for (var i = firstFrom(_filled, start); i < end; i++) {
      // An entry of zeros tells nothing.
      if (wanted.contains(_filled[i])) continue;
      words.setUint16(_entries[i], 0, .little);
    }
  }
}
