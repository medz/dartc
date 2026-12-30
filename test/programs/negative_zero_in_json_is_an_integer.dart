import 'dart:convert';

/// The value of [text] by every way to decode it, which have to agree.
Object? decode(String text) {
  final chunked = <Object?>[];
  final sink = json.decoder.startChunkedConversion(
    ChunkedConversionSink.withCallback(chunked.addAll),
  );
  for (var at = 0; at < text.length; at++) {
    sink.add(text[at]);
  }
  sink.close();

  final bytes = <Object?>[];
  final byteSink = utf8.decoder
      .fuse(json.decoder)
      .startChunkedConversion(ChunkedConversionSink.withCallback(bytes.addAll));
  for (final byte in utf8.encode(text)) {
    byteSink.add([byte]);
  }
  byteSink.close();

  final value = jsonDecode(text);
  for (final other in [
    chunked.single,
    bytes.single,
    json.fuse(utf8).decode(utf8.encode(text)),
    utf8.decoder.fuse(json.decoder).convert(utf8.encode(text)),
    (jsonDecode('["\u4e2d", $text]') as List)[1],
    (jsonDecode('{"key":$text}') as Map)['key'],
  ]) {
    if ('$other ${other is int}' != '$value ${value is int}') {
      throw StateError('$text is $value and $other');
    }
  }
  return value;
}

void main() {
  for (final text in [
    '0',
    '-0',
    ' -0 ',
    '-1',
    '-0.0',
    '-0e0',
    '-0E-2',
    '0.0',
  ]) {
    final value = decode(text);
    print('$text: $value ${value is int ? 'int' : 'double'}');
  }
  print(jsonDecode('-0') as int);
  print((jsonDecode('[-0,-0,1]') as List).cast<int>());

  print([int.parse('-0'), int.tryParse('-0'), int.parse('-0', radix: 16)]);
  for (final text in ['-0', '-0x0', '-0.0', '-0e0']) {
    final value = num.parse(text);
    print('$text: $value ${value is int ? 'int' : 'double'}');
  }
}
