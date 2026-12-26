import 'dart:math';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/src/cipher_suite.dart';
import 'package:tls/src/offer.dart';
import 'package:tls/tls.dart';

/// What the server chooses for a client that likes [suites], the first most.
CipherSuite? _chosen(List<int> suites) {
  final record = TlsClient(host: 'a.test', random: Random(1)).takeOutput()!;
  final hello = Uint8List.fromList(record.sublist(5));
  // The kind, the length, the version, the random bytes and the session.
  final start = 4 + 2 + 32 + 1 + hello[4 + 2 + 32];
  final list = ByteData.sublistView(hello, start);
  final count = list.getUint16(0) ~/ 2;
  for (var i = 0; i < count; i++) {
    // The last one is not known to anybody.
    list.setUint16(2 + 2 * i, i < suites.length ? suites[i] : 0x5a5a);
  }
  return ClientOffer.of(hello, allowsTls12: true).suiteFor(.curve);
}

void main() {
  test('each suite has one place, those of TLS 1.3 first', () {
    final all = CipherSuite.values, liked = CipherSuite.liked;
    expect(liked, unorderedEquals(all));
    expect(liked.take(3), unorderedEquals(all.take(3)));
  });

  test('a client without instructions for AES gets ChaCha20', () {
    expect(_chosen([0x3a3a, 0x1303, 0x1301]), CipherSuite.chaCha20);
  });

  test('the server likes one best where the client has others first', () {
    final best = CipherSuite.liked.first;
    expect(_chosen([0x1302, 0x1301, 0x1303]), best);
    expect(_chosen([0x1302, 0x1301]), CipherSuite.aes128);
    expect(_chosen([0x1302]), CipherSuite.aes256);
    expect(_chosen([0x3a3a]), isNull);
  });
}
