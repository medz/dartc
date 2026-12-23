part of 'io.dart';

/// What both sides agreed on to make messages smaller.
/// [RFC 7692](https://www.rfc-editor.org/rfc/rfc7692)
typedef _DeflateTerms = ({
  int clientBits,
  int serverBits,
  bool clientStartsAnew,
  bool serverStartsAnew,
});

abstract final class _DeflateNegotiation() {
  static const name = 'permessage-deflate';
  static const _clientBits = 'client_max_window_bits';
  static const _serverBits = 'server_max_window_bits';
  static const _clientAnew = 'client_no_context_takeover';
  static const _serverAnew = 'server_no_context_takeover';

  /// The header that a client asks with.
  static String offer(CompressionOptions options) => [
    name,
    if (options.clientNoContextTakeover) _clientAnew,
    if (options.serverNoContextTakeover) _serverAnew,
    if (options.serverMaxWindowBits case final bits?) '$_serverBits=$bits',
    switch (options.clientMaxWindowBits) {
      null => _clientBits,
      final bits => '$_clientBits=$bits',
    },
  ].join('; ');

  static List<HeaderValue> _extensions(HttpHeaders headers) => [
    for (final text in headers['sec-websocket-extensions'] ?? const <String>[])
      for (final part in text.split(',')) HeaderValue.parse(part),
  ];

  /// The bits that [text] tells, 0 if they are invalid.
  static int _bits(String? text) {
    final bits = _HttpConnection._number(text ?? '') ?? 0;
    return bits >= 8 && bits <= 15 ? bits : 0;
  }

  static bool _isKnown(HeaderValue extension) =>
      extension.value.toLowerCase() == name &&
      extension.parameters.entries.every(
        (parameter) => switch (parameter.key) {
          _clientAnew || _serverAnew => parameter.value == null,
          _serverBits => _bits(parameter.value) > 0,
          _clientBits => parameter.value == null || _bits(parameter.value) > 0,
          _ => false,
        },
      );

  /// The answer of a server to the first offer that it can take.
  static (_DeflateTerms, String)? accept(
    HttpHeaders headers,
    CompressionOptions options,
  ) {
    if (!options.enabled) return null;
    for (final extension in _extensions(headers)) {
      if (!_isKnown(extension)) continue;
      final HeaderValue(:parameters) = extension;
      final knowsBits = parameters.containsKey(_clientBits);
      final asked = options.clientMaxWindowBits ?? 15;
      // Without the parameter the client only knows the largest window.
      if (!knowsBits && asked < 15) continue;
      final serverBits = min(
        options.serverMaxWindowBits ?? 15,
        parameters.containsKey(_serverBits)
            ? _bits(parameters[_serverBits])
            : 15,
      );
      final clientBits = min(
        asked,
        parameters[_clientBits] == null ? 15 : _bits(parameters[_clientBits]),
      );
      final terms = (
        clientBits: clientBits,
        serverBits: serverBits,
        clientStartsAnew:
            options.clientNoContextTakeover ||
            parameters.containsKey(_clientAnew),
        serverStartsAnew:
            options.serverNoContextTakeover ||
            parameters.containsKey(_serverAnew),
      );
      final answer = [
        name,
        if (terms.clientStartsAnew) _clientAnew,
        if (terms.serverStartsAnew) _serverAnew,
        if (serverBits < 15) '$_serverBits=$serverBits',
        if (clientBits < 15) '$_clientBits=$clientBits',
      ].join('; ');
      return (terms, answer);
    }
    return null;
  }

  /// What the server chose from our offer, or null for nothing.
  static _DeflateTerms? chosen(
    HttpHeaders headers,
    CompressionOptions options,
  ) {
    final extensions = _extensions(headers);
    if (extensions.isEmpty) return null;
    final HeaderValue(:parameters) = extensions.first;
    final bits = _bits(parameters[_serverBits] ?? '15');
    if (extensions.length > 1 ||
        !options.enabled ||
        !_isKnown(extensions.first) ||
        parameters.containsKey(_clientBits) &&
            parameters[_clientBits] == null ||
        bits > (options.serverMaxWindowBits ?? 15) ||
        options.serverNoContextTakeover &&
            !parameters.containsKey(_serverAnew)) {
      throw const WebSocketException('The server chose what was not offered');
    }
    return (
      clientBits: min(
        options.clientMaxWindowBits ?? 15,
        _bits(parameters[_clientBits] ?? '15'),
      ),
      serverBits: bits,
      clientStartsAnew:
          options.clientNoContextTakeover ||
          parameters.containsKey(_clientAnew),
      serverStartsAnew: parameters.containsKey(_serverAnew),
    );
  }
}

/// Makes messages smaller, and gives those of the other side.
final class _Deflate(
  final int _ownBits,
  final int _otherBits, {
  required final bool startsAnew,
  required final bool otherStartsAnew,
}) {
  factory of(_DeflateTerms terms, {required bool isServer}) => isServer
      ? _Deflate(
          terms.serverBits,
          terms.clientBits,
          startsAnew: terms.serverStartsAnew,
          otherStartsAnew: terms.clientStartsAnew,
        )
      : _Deflate(
          terms.clientBits,
          terms.serverBits,
          startsAnew: terms.clientStartsAnew,
          otherStartsAnew: terms.serverStartsAnew,
        );

  RawZLibFilter? _deflater, _inflater;

  /// What ends the data of a message, and is left out.
  static const _end = [0, 0, 0xff, 0xff];

  Uint8List deflate(List<int> content) {
    final filter = _deflater ??= .deflateFilter(
      raw: true,
      windowBits: _ownBits,
    );
    if (startsAnew) _deflater = null;
    if (content.isNotEmpty) filter.process(content, 0, content.length);
    final bytes = BytesBuilder(copy: false);
    while (true) {
      final part = filter.processed();
      if (part == null) break;
      bytes.add(part);
    }
    final all = bytes.takeBytes();
    return all.length < _end.length
        // Nothing new to flush: an empty block.
        ? Uint8List(1)
        : Uint8List.sublistView(all, 0, all.length - _end.length);
  }

  Uint8List inflate(List<int> content, int most) {
    final filter = _inflater ??= .inflateFilter(
      raw: true,
      windowBits: _otherBits,
    );
    if (otherStartsAnew) _inflater = null;
    final bytes = BytesBuilder(copy: false);
    try {
      for (final data in [content, _end]) {
        if (data.isEmpty) continue;
        filter.process(data, 0, data.length);
        while (true) {
          final part = filter.processed();
          if (part == null) break;
          bytes.add(part);
          if (bytes.length > most) _FrameReader._refuseSize();
        }
      }
    } on FormatException {
      throw const _WebSocketFailure(
        WebSocketStatus.invalidFramePayloadData,
        'Damaged data',
      );
    }
    return bytes.takeBytes();
  }
}
