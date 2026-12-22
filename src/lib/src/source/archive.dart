import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:dartc_driver/dartc_driver.dart' show StandardLibraries;

import 'sdk.dart';

/// A compressed payload followed by its directory. Equal files share one
/// range across targets. The reader decodes only the selected target's files.
final class SdkArchive(final String _bytes) {
  static String pack(List<SdkSources> targets) {
    final data = BytesBuilder(copy: false);
    final ranges = <String, List<int>>{};
    List<int> add(String path, String source) => ranges.putIfAbsent(source, () {
      final start = data.length;
      data.add(utf8.encode(path.endsWith('.dart') ? _source(source) : source));
      return [start, data.length];
    });

    Map<String, List<int>> addAll(Map<String, String> files) => {
      for (final MapEntry(:key, :value) in files.entries) key: add(key, value),
    };
    final directory = [
      addAll(targets.first.standard.files),
      for (final sdk in targets) [sdk.names, addAll(sdk.files)],
    ];
    final offset = data.length;
    data.add(utf8.encode(jsonEncode(directory)));
    data.add((ByteData(4)..setUint32(0, offset)).buffer.asUint8List());
    return String.fromCharCodes(ZLibCodec(level: 9).encode(data.takeBytes()));
  }

  final _views = <int, SdkSources>{};

  SdkSources view(int index) => _views[index] ??= _unpack(index);

  SdkSources _unpack(int index) {
    final decoded = ZLibCodec().decode(latin1.encode(_bytes));
    final data = decoded is Uint8List ? decoded : Uint8List.fromList(decoded);
    String text(int start, int end) =>
        utf8.decode(Uint8List.sublistView(data, start, end));
    final end = data.length - 4;
    final offset = ByteData.sublistView(data, end).getUint32(0);
    final directory = jsonDecode(text(offset, end)) as List<Object?>;
    Map<String, String> files(Object? ranges) => {
      for (final MapEntry(:key, :value)
          in (ranges as Map<String, Object?>).entries)
        key: switch (value) {
          [int start, int stop] => text(start, stop),
          _ => throw const FormatException('Invalid file range.'),
        },
    };
    final [names as List<Object?>, ranges] =
        directory[index + 1] as List<Object?>;
    return SdkSources(
      files(ranges),
      names.cast(),
      standard: StandardLibraries(files(directory.first)),
    );
  }
}

/// The executable needs code and line numbers, not documentation. Use the
/// scanner's comment tokens so that strings and language directives survive.
String _source(String source) {
  final unit = parseString(content: source, throwIfDiagnostics: false).unit;
  final out = StringBuffer();
  var start = 0;
  for (var token = unit.beginToken; ; token = token.next!) {
    for (
      Token? comment = token.precedingComments;
      comment != null;
      comment = comment.next
    ) {
      if (!comment.lexeme.startsWith('///')) continue;
      out.write(source.substring(start, comment.offset));
      start = comment.end;
    }
    if (token.isEof) break;
  }
  return (out..write(source.substring(start))).toString();
}
