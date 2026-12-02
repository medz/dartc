import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'inflate.dart';
import 'sdk.dart';
import 'sdk_files.dart';

/// The bytes stored in a compressed one-byte string.
Uint8List unpackSdkBytes(String text) => inflate(latin1.encode(text));

/// Decodes a JSON asset held as DEFLATE bytes in a one-byte string.
Object? unpackSdkData(String text) =>
    jsonDecode(utf8.decode(unpackSdkBytes(text)));

/// The installed SDKs of the targets in a standalone compiler.
final class SdkArchive(
  final String _bytes, [
  final SdkFiles _assets = const {},
]) {
  /// Packs the SDKs in selection order. A one-byte string holds DEFLATE's bytes.
  static String pack(List<SdkSources> targets) {
    final paths = {for (final sdk in targets) ...sdk.files.keys};
    final data = [
      [for (final sdk in targets) sdk.names],
      {
        for (final path in paths)
          path: _file([for (final sdk in targets) sdk.files[path]]),
      },
    ];
    return String.fromCharCodes(
      ZLibCodec(raw: true, level: 9).encode(utf8.encode(jsonEncode(data))),
    );
  }

  /// A shared text, or each version as a change to an earlier one. The common
  /// ends never overlap, so replacing their middle preserves all UTF-16 units.
  static Object _file(List<String?> versions) {
    final first = versions.first;
    if (first != null && versions.every((text) => text == first)) return first;
    Object? encode(int index) {
      final text = versions[index];
      if (text == null) return null;
      Object entry = text;
      var shared = 0;
      for (var i = 0; i < index; i++) {
        final base = versions[i];
        if (base == null) continue;
        if (base == text) return i;
        final shortest = min(text.length, base.length);
        var head = 0, tail = 0;
        while (head < shortest &&
            text.codeUnitAt(head) == base.codeUnitAt(head)) {
          head++;
        }
        while (head + tail < shortest &&
            text.codeUnitAt(text.length - 1 - tail) ==
                base.codeUnitAt(base.length - 1 - tail)) {
          tail++;
        }
        if (head + tail > shared) {
          shared = head + tail;
          entry = [
            i,
            head,
            base.length - tail,
            text.substring(head, text.length - tail),
          ];
        }
      }
      return entry;
    }

    return [for (var i = 0; i < versions.length; i++) encode(i)];
  }

  static String? _content(List<Object?> versions, int index) =>
      switch (versions[index]) {
        int earlier => _content(versions, earlier),
        [int earlier, int start, int end, String replacement] => _content(
          versions,
          earlier,
        )!.replaceRange(start, end, replacement),
        final text => text as String?,
      };

  late final _data = unpackSdkData(_bytes) as List<Object?>;
  final _views = <int, SdkSources>{};

  /// The SDK at the same position in the list given to [pack].
  SdkSources view(int index) => _views[index] ??= _unpack(index);

  SdkSources _unpack(int index) {
    final [names as List<Object?>, files as Map<String, Object?>] = _data;
    return SdkSources(
      {
        for (final MapEntry(:key, :value) in files.entries)
          key: ?(value is String
              ? value
              : _content(value as List<Object?>, index)),
      },
      (names[index] as List<Object?>).cast(),
      assets: _assets,
    );
  }
}
