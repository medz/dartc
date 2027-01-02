import 'dart:typed_data';

import 'package:dartc_digest/dartc_digest.dart';
import 'package:dartc_linker/dartc_linker.dart';
import 'package:dartc_object/dartc_object.dart' show MachoMachine;

import 'code_signature.dart';
import 'fixups.dart';
import 'layout.dart';

/// The places of an image whose addresses the loader fills in. Those of a page
/// are a chain.
final class MachoPlaces({
  required super.text,
  required super.constants,
  required super.objects,
  required super.data,
  required final MachoMachine _machine,

  /// The addresses of all words in the chains of the constant objects.
  required final Int64List _filled,

  /// Where the segment of these starts, and where the file has the start of the
  /// chain in each of its pages.
  required final int _segment,
  required final int _starts,

  /// How many bytes the signature is of, and where their hashes are.
  required final int _signed,
  required final int _hashes,
}) extends LinkedPlaces {
  factory of(
    MachoLayout layout,
    FixedSegment? objects, {
    required int signatureOffset,
    required String identifier,
  }) {
    LinkedPlace place(int at, int bytes) =>
        (address: at, offset: at, bytes: bytes);
    return MachoPlaces(
      text: place(layout.textOffset, layout.codeBytes),
      constants: place(layout.constantsOffset, layout.constantBytes),
      objects: place(layout.constObjectsOffset, layout.constObjectBytes),
      data: place(layout.dataOffset, layout.dataFileBytes),
      machine: layout.machine,
      filled: .fromList([
        if (objects != null)
          for (final at in objects.positions) objects.offset + at,
      ]),
      segment: objects?.offset ?? 0,
      starts: objects == null
          ? 0
          : layout.linkOffset + firstChainStarts(layout.segments),
      signed: signatureOffset,
      hashes: signatureOffset + signatureHashes(identifier),
    );
  }

  @override
  void setAddress(ByteData words, int address, int target) {
    final at = offsetOf(address);
    words.setUint64(
      at,
      words.getUint64(at, .little) & chainDistance(0xfff) | target,
      .little,
    );
  }

  @override
  void markAddresses(ByteData words, int start, int bytes, Set<int> wanted) {
    final end = start + bytes, pageBytes = _machine.pageBytes;
    final first = (start - _segment) ~/ pageBytes;
    for (var page = first; _segment + page * pageBytes < end; page++) {
      final from = _segment + page * pageBytes;
      final chain = [
        for (
          var i = firstFrom(_filled, from);
          i < _filled.length && _filled[i] < from + pageBytes;
          i++
        )
          if (_filled[i] case final at
              when at < start || at >= end || wanted.contains(at))
            at,
      ];
      words.setUint16(
        _starts + 2 * page,
        chain.isEmpty ? noChain : chain.first - from,
        .little,
      );
      for (final (i, address) in chain.indexed) {
        final next = i + 1 < chain.length ? chain[i + 1] : address;
        final at = offsetOf(address);
        words.setUint64(
          at,
          words.getUint64(at, .little) & ~chainDistance(0xfff) |
              chainDistance((next - address) ~/ 4),
          .little,
        );
      }
    }
  }

  @override
  void sign(Uint8List image, Uint8List linked) {
    final pageBytes = _machine.pageBytes;
    final words = ByteData.sublistView(image);
    final before = ByteData.sublistView(linked);
    bool isSame(int start, int end) {
      var at = start;
      for (; at + 8 <= end; at += 8) {
        if (words.getUint64(at, .little) != before.getUint64(at, .little)) {
          return false;
        }
      }
      for (; at < end; at++) {
        if (image[at] != linked[at]) return false;
      }
      return true;
    }

    for (var start = 0, hash = _hashes; start < _signed; hash += 32) {
      final next = start + pageBytes, end = next < _signed ? next : _signed;
      if (!isSame(start, end)) {
        image.setAll(hash, sha256(.sublistView(image, start, end)));
      }
      start = next;
    }
  }
}
