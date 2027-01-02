/// Gives the sections of an image their addresses and applies relocations.
library;

import 'dart:typed_data';

import 'package:dartc_object/dartc_object.dart';

int symbolAddress(Map<String, int> symbols, String name) =>
    symbols[name] ?? (throw ImageError('No symbol $name.'));

/// The object that a linker last made an image of, with the address of each of
/// its symbols, from which a tool tells what the bytes of the image hold. Only
/// code with assertions keeps it, so dartc pays nothing for it.
(NativeObject, Map<String, int>)? lastLinked;

/// The platform assigns the section starts. Symbol values and all
/// distances between them then follow from the in-memory object.
extension ImageSections on NativeObject {
  Map<String, int> addresses({
    required int textAt,
    required int stubsAt,
    required int stubBytes,
    required int constantsAt,
    required int objectsAt,
    required int dataAt,
  }) {
    final symbols = {
      for (final (i, name) in externals.indexed) name: stubsAt + i * stubBytes,
      for (final (offsets, start) in [
        (text.symbols, textAt),
        (constants.offsets, constantsAt),
        (readOnly.offsets, objectsAt),
        (data.offsets, dataAt),
      ])
        for (final MapEntry(:key, :value) in offsets.entries)
          key: start + value,
      for (final overlay in overlays)
        ...overlay.addresses(dataAt + data.offsets[overlay.space]!),
    };
    assert(() {
      lastLinked = (this, symbols);
      return true;
    }());
    return symbols;
  }

  List<LinkedOverlay> linkedOverlays(Map<String, int> symbols) => [
    for (final overlay in overlays) _linkedOverlay(overlay, symbols),
  ];

  LinkedOverlay _linkedOverlay(Overlay overlay, Map<String, int> symbols) {
    final Overlay(:at, :code, :constantsAt, :dataAt) = overlay;
    final space = symbolAddress(symbols, overlay.space);
    final bytes = Uint8List(overlay.bytes)
      ..setAll(0, code.linkedText(symbols, space + at))
      ..setAll(constantsAt, code.linkedConstants(symbols))
      ..setAll(dataAt, code.readOnly.bytes);
    final words = ByteData.sublistView(bytes), pointers = <int>[];
    code.readOnly.pointers.forEach((offset, target) {
      final place = dataAt + offset;
      final distance = symbolAddress(symbols, target) - space;
      words.setInt64(place, distance, .little);
      pointers.add(place);
    });
    return (bytes: bytes, pointers: pointers);
  }

  /// A link borrows sections that need no patching. The symbolic input
  /// remains available to another link.
  Uint8List linkedConstants(Map<String, int> symbols) =>
      constants.differences.isEmpty
      ? constants.bytes
      : ByteImage(constantChunks(symbols), constants.bytes.length).bytes;

  Iterable<Uint8List> constantChunks(Map<String, int> symbols) =>
      distanceChunks(constants, symbols);

  Iterable<Uint8List> distanceChunks(
    DataSection section,
    Map<String, int> symbols,
  ) => _relocate(section.bytes, section.differences, (site) => site.offset, (
    data,
    start,
    site,
  ) {
    final (:offset, :base, :target) = site;
    final address = symbolAddress(symbols, target);
    data.setUint32(
      offset - start,
      _signed(address - symbolAddress(symbols, base), target),
      .little,
    );
  });

  Uint8List linkedText(Map<String, int> symbols, int textAddress) =>
      text.relocations.isEmpty
      ? text.bytes
      : ByteImage(textChunks(symbols, textAddress), text.bytes.length).bytes;

  Iterable<Uint8List> textChunks(Map<String, int> symbols, int textAddress) =>
      _relocate(text.bytes, text.relocations, (site) => site.offset, (
        words,
        start,
        site,
      ) {
        final Relocation(:offset, :kind) = site;
        bindText(
          words,
          offset - start,
          textAddress + offset,
          site,
          symbols,
          page: kind == .pageOffset12 ? text.pageAddend(offset) : 0,
        );
      });

  /// One past the last initialized byte. An in-place fixup needs a
  /// file-backed word even if all its bits are initially zero.
  int initializedBytes({required bool inPlace}) {
    final bytes = data.bytes;
    var end = bytes.length;
    while (end & 7 != 0 && bytes[end - 1] == 0) {
      end--;
    }
    if (end & 7 == 0) {
      final words = ByteData.sublistView(bytes);
      while (end > 0 && words.getUint64(end - 8, .little) == 0) {
        end -= 8;
      }
    }
    if (inPlace) {
      for (final offset in data.pointers.keys) {
        if (end < offset + 8) end = offset + 8;
      }
    }
    return end;
  }
}

/// Where a section of a linked image is in memory and in the file, and how many
/// bytes of it the file has.
typedef LinkedPlace = ({int address, int offset, int bytes});

/// What a tool needs to change parts of an image that is linked.
abstract base class LinkedPlaces({
  required final LinkedPlace text,
  required final LinkedPlace constants,
  required final LinkedPlace objects,
  required final LinkedPlace data,
}) {
  /// Where the file has the word at [address] of an object or a variable.
  int offsetOf(int address) {
    final place = address < data.address ? objects : data;
    return address - place.address + place.offset;
  }

  /// Has the word at [address] hold [number], which is no address. False if it
  /// is not in the file.
  bool setNumber(ByteData words, int address, int number) {
    final (address: first, :bytes, offset: _) = address < data.address
        ? objects
        : data;
    if (address < first || address + 8 > first + bytes) return false;
    words.setInt64(offsetOf(address), number, .little);
    return true;
  }

  /// Has the word at [address], which holds one, hold [target].
  void setAddress(ByteData words, int address, int target);

  /// Notes in [words], the file, which words hold addresses among the [bytes]
  /// at [start], all of which did: those at the addresses [wanted], and none
  /// else. Each of these has its address already.
  void markAddresses(ByteData words, int start, int bytes, Set<int> wanted);

  /// Has the system take [image], which is not the same as [linked] any more.
  void sign(Uint8List image, Uint8List linked) {}
}

/// The place of the first of [sorted] that is not below [address].
int firstFrom(Int64List sorted, int address) {
  var low = 0, high = sorted.length;
  while (low < high) {
    final middle = (low + high) >> 1;
    sorted[middle] < address ? low = middle + 1 : high = middle;
  }
  return low;
}

/// An image that was linked, and where its parts are.
typedef LinkedImage = ({
  NativeObject object,
  Map<String, int> addresses,
  LinkedPlaces places,
});

/// Takes the image that was linked, if its system tells the places.
typedef LinkedOutput = void Function(LinkedImage image);

/// Writes at the place [local] of [words] what the code at the address [at] has
/// for its reference [site]. An instruction of ARM64 that gets the low bits
/// takes the page of what is [page] bytes behind the symbol.
void bindText(
  ByteData words,
  int local,
  int at,
  Relocation site,
  Map<String, int> symbols, {
  int page = 0,
}) {
  final Relocation(:kind, :symbol, :addend) = site;
  final base = symbolAddress(symbols, symbol), target = base + addend;
  switch (kind) {
    case .call26:
      bindArm64Branch(words, local, target - at + local, symbol);
    case .page21:
      final word = words.getUint32(local, .little) & 0x9f00001f;
      words.setUint32(
        local,
        word | arm64PageField(at, target, symbol),
        .little,
      );
    case .pageOffset12:
      // The ADRP selects the page. Scaled accesses can reach beyond it.
      final word = words.getUint32(local, .little);
      final scale = arm64LoadScale(word) ?? 0;
      final low = target - ((base + page) & ~0xfff);
      if (low < 0 || low >= 4096 << scale || low % (1 << scale) != 0) {
        throw ImageError('Cannot encode ARM64 offset $low for $symbol.');
      }
      words.setUint32(
        local,
        (word & ~(0xfff << 10)) | (low >> scale) << 10,
        .little,
      );
    case .call32 || .relative32:
      words.setUint32(local, _signed(target - (at + 4), symbol), .little);
    case .inImage:
      words.setUint32(local, target, .little);
  }
}

/// Relocations can arrive in instruction-selection order. Bucket them once
/// by file offset and only copy the current chunk if it needs patching.
Iterable<Uint8List> _relocate<T>(
  Uint8List bytes,
  List<T> sites,
  int Function(T) offset,
  void Function(ByteData, int, T) patch,
) sync* {
  if (sites.isEmpty) {
    yield bytes;
    return;
  }
  const width = 64 * 1024;
  final groups = List<List<T>?>.filled(
    (bytes.length + width - 1) ~/ width,
    null,
  );
  if (bytes.length <= width) {
    groups[0] = sites;
  } else {
    for (final site in sites) {
      (groups[offset(site) ~/ width] ??= []).add(site);
    }
  }
  var start = 0;
  for (var index = 0; start < bytes.length; index++) {
    final group = groups[index];
    groups[index] = null;
    var end = (index + 1) * width;
    if (end > bytes.length) end = bytes.length;
    if (group == null) {
      yield Uint8List.sublistView(bytes, start, end);
    } else {
      // An unaligned x64 displacement can straddle the nominal boundary.
      for (final site in group) {
        final limit = offset(site) + 4;
        if (limit > end) end = limit;
      }
      final chunk = Uint8List(end - start)
        ..setRange(0, end - start, bytes, start);
      final words = ByteData.sublistView(chunk);
      for (final site in group) {
        patch(words, start, site);
      }
      yield chunk;
    }
    start = end;
  }
}

int _signed(int value, String symbol) {
  if (value != value.toSigned(32)) {
    throw ImageError('$symbol is out of reach.');
  }
  return value.toUnsigned(32);
}

/// What the compiler asks of the system that runs a program, for one
/// instruction set. A target has one, and nothing else tells systems apart
/// where files are written.
abstract interface class Platform() {
  /// The largest page that a processor of the target can have.
  int get pageBytes;

  /// The bytes that signing adds to a module of [length] bytes, which is none
  /// where the system loads modules unsigned.
  int signatureBytes(int length, String name);

  /// The module with its signature, if the system wants one. Its first
  /// [codeBytes] are code.
  Uint8List signModule(ByteImage module, String name, int codeBytes);

  /// The executable of [code], which starts at [entry]. With [hasThreadWord],
  /// each thread has a word of its own.
  ByteImage linkCommand(
    NativeObject code, {
    required String entry,
    required String identifier,
    required bool namesFunctions,
    bool hasThreadWord = false,
    OverlayOutput? overlays,
    LinkedOutput? onLinked,
  });

  /// The shared library of [code] in the file called [file]. Programs load it
  /// by [loadName] where the system keeps that in the library.
  Uint8List linkLibrary(
    NativeObject code, {
    required String file,
    required String loadName,
    required bool namesFunctions,
  });

  /// The object of [code], which keeps its references for a host linker.
  Uint8List writeObject(NativeObject code);

  /// The static library of the library called [file], which holds [object]
  /// and tells that it defines [names].
  Uint8List writeArchive(Uint8List object, String file, Iterable<String> names);

  /// What linkers need to bind a program to the shared library called
  /// [file], if they do not read the library itself.
  Uint8List? writeLinkedNames(String file, Iterable<String> names);

  /// The file [name] with code of C that [bytes] gives, an object or a library
  /// of them. A use of it throws [ImageError] if programs cannot have it.
  InputLibrary readInput(Uint8List Function() bytes, String name);

  /// Chooses what a program needs of [libraries].
  InputLink chooseFrom(List<InputLibrary> libraries);
}
