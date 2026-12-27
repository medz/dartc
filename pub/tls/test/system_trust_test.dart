import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tls/io.dart';
import 'package:tls/src/system_trust.dart';

import 'support/server.dart';

void main() {
  if (!systemJudges) return;

  Future<TlsFailure?> judge(
    List<Uint8List> certificates, {
    String? host = 'github.com',
    int? now,
  }) async => judgeBySystem(certificates, host: host, now: now ?? _day);
  Matcher failsWith(Alert alert) =>
      isA<TlsFailure>().having((it) => it.alert, 'alert', alert);

  test('the system trusts a server of the Internet', () async {
    expect(await judge(_chain), isNull);
    expect(await judge(_chain, host: 'www.GitHub.com.'), isNull);
  });

  test('what cannot be read is left out, but not the server', () async {
    expect(await judge([_chain[0], Uint8List(9), ..._chain.skip(1)]), isNull);
    expect(() => judge([Uint8List(9)]), throwsA(isA<TlsFailure>()));
  });

  test('a certificate is for some names and some time', () async {
    expect(
      await judge(_chain, host: 'example.com'),
      failsWith(.badCertificate),
    );
    for (final year in [2025, 2028]) {
      expect(
        await judge(_chain, now: DateTime.utc(year).microsecondsSinceEpoch),
        failsWith(.certificateExpired),
        reason: '$year',
      );
    }
  });

  test('the certificate of a server is not that of a client', () async {
    expect(await judge(_chain, host: null), isA<TlsFailure>());
  });

  test('the system does not know every signer', () async {
    expect(await judge([_unknown], host: 'server.test'), failsWith(.unknownCa));
  });

  test(
    'a connection asks the system unless it is told whom to trust',
    () async {
      final listener = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(listener.close);
      listener.listen((socket) {
        final server = NewServer();
        socket.listen(
          (bytes) => socket.add(server.take(bytes)),
          onError: (_) {},
        );
      });
      Future<TlsSocket> connect({BadCertificate? onBadCertificate}) async =>
          TlsSocket.secure(
            await Socket.connect('127.0.0.1', listener.port),
            host: 'server.test',
            onBadCertificate: onBadCertificate,
          );
      // The certificate is for a hundred years, which macOS may say first.
      final isRefused = anyOf(
        failsWith(.unknownCa),
        failsWith(.certificateUnknown),
      );
      await expectLater(connect(), throwsA(isRefused));
      TlsFailure? told;
      final client = await connect(
        onBadCertificate: (failure, _) {
          told = failure;
          return true;
        },
      );
      client.destroy();
      expect(told, isRefused);
    },
  );
}

/// A day on which [_chain] holds.
final _day = DateTime.utc(2026, 12, 25).microsecondsSinceEpoch;

/// A certificate for `server.test` that signs itself and holds on [_day]. It is
/// as macOS wants it: for a short time, and for servers alone.
final _unknown = base64.decode(
  'MIIBmjCCAUCgAwIBAgIUFClgok4/K9b7YktCp0UqOaYGadcwCgYIKoZIzj0EAwIwFjEUMBIG'
  'A1UEAwwLc2VydmVyLnRlc3QwHhcNMjYxMjIwMDAwMDAwWhcNMjcwMzIwMDAwMDAwWjAWMRQw'
  'EgYDVQQDDAtzZXJ2ZXIudGVzdDBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABPI5dgXpLWWm'
  'wQOPNYAClfQfBQdS2+w5qavxhCFLeBkmsE/IIatJCXthAULGq8FMgC26yVN+m6/PdFpTpfpz'
  'PsejbDBqMAwGA1UdEwEB/wQCMAAwDgYDVR0PAQH/BAQDAgeAMBMGA1UdJQQMMAoGCCsGAQUF'
  'BwMBMB0GA1UdDgQWBBQwPCvBEXeaUyCHxr7R8g4FnZphGTAWBgNVHREEDzANggtzZXJ2ZXIu'
  'dGVzdDAKBggqhkjOPQQDAgNIADBFAiB2nJzaChrBE0dlH0xv+STQCdTw5JSC7pYV7WwbyWVy'
  'DQIhANIl/wTLd/WactSAeKz6ieODr21v0/z+8tT+smn3DeKC',
);

/// What github.com sent on [_day]. If a system no longer trusts one of the
/// signers, or a log that has them, `openssl s_client -showcerts` gets others.
final _chain = [
  base64.decode(
    'MIID9DCCA5ugAwIBAgIQPh1gJrSwrqJ53KLvu87YKzAKBggqhkjOPQQDAjBgMQswCQYDVQQG'
    'EwJHQjEYMBYGA1UEChMPU2VjdGlnbyBMaW1pdGVkMTcwNQYDVQQDEy5TZWN0aWdvIFB1Ymxp'
    'YyBTZXJ2ZXIgQXV0aGVudGljYXRpb24gQ0EgRFYgRTM2MB4XDTI2MTAzMDAwMDAwMFoXDTI3'
    'MDEyNzIzNTk1OVowFTETMBEGA1UEAxMKZ2l0aHViLmNvbTBZMBMGByqGSM49AgEGCCqGSM49'
    'AwEHA0IABDfKd4nH+v687AH/LbUBuI5oXVsDbbLwRkLBCDbDmYWcrpxd8+9O0uPHpIgjAQ0g'
    'BToGy66v4d70x/jgDoosK3ejggKAMIICfDAfBgNVHSMEGDAWgBQXmagEwW/kLXCoChA9A9Pp'
    'GrgmYzAdBgNVHQ4EFgQUjLAqHq7uhl0AATWx5YtpI6U+PHEwDgYDVR0PAQH/BAQDAgeAMAwG'
    'A1UdEwEB/wQCMAAwEwYDVR0lBAwwCgYIKwYBBQUHAwEwSQYDVR0gBEIwQDA0BgsrBgEEAbIx'
    'AQICBzAlMCMGCCsGAQUFBwIBFhdodHRwczovL3NlY3RpZ28uY29tL0NQUzAIBgZngQwBAgEw'
    'gYQGCCsGAQUFBwEBBHgwdjBPBggrBgEFBQcwAoZDaHR0cDovL2NydC5zZWN0aWdvLmNvbS9T'
    'ZWN0aWdvUHVibGljU2VydmVyQXV0aGVudGljYXRpb25DQURWRTM2LmNydDAjBggrBgEFBQcw'
    'AYYXaHR0cDovL29jc3Auc2VjdGlnby5jb20wJQYDVR0RBB4wHIIKZ2l0aHViLmNvbYIOd3d3'
    'LmdpdGh1Yi5jb20wggEMBgorBgEEAdZ5AgQCBIH9BIH6APgAdQBGojlnxg22RofGbz35mZR2'
    'k6amESCEV9VV5+PQodm2RgAAAaGKLocgAAAEAwBGMEQCICIQbbpOkqdkpMHlEO4IaqjUE51G'
    'dnAX8lTdfJqayeUyAiBW+rfEnQghzD2sljP8DmiE364OeNXjRLnoS4/+EDmBMQB/AKKBABhz'
    'ThduHUfglUDzgbpUZpfNY6hDUHFuuAlO2vENAAABoYouiCYACAAABQAyHujyBAMASDBGAiEA'
    'qR77xK7WOstHFrsyltQlPHqO5UAlaD5EUGgfV+SyHngCIQCTdXIrVaNFlwq2jVoU6eq3LTDt'
    'gBbBB8AS6pKHuIF94DAKBggqhkjOPQQDAgNHADBEAiAiIVULRbVeXo166wK3Vp15eud/nlbN'
    'Ta+j4FUnKD6GYAIgBcK3WmeV05N87KRIoaIV/h97FykBOCulKBsCT9qemhg=',
  ),
  base64.decode(
    'MIIDXzCCAuagAwIBAgIQNuBZ7YiN1Xrt1XC2cn+b2jAKBggqhkjOPQQDAzBfMQswCQYDVQQG'
    'EwJHQjEYMBYGA1UEChMPU2VjdGlnbyBMaW1pdGVkMTYwNAYDVQQDEy1TZWN0aWdvIFB1Ymxp'
    'YyBTZXJ2ZXIgQXV0aGVudGljYXRpb24gUm9vdCBFNDYwHhcNMjEwMzIyMDAwMDAwWhcNMzYw'
    'MzIxMjM1OTU5WjBgMQswCQYDVQQGEwJHQjEYMBYGA1UEChMPU2VjdGlnbyBMaW1pdGVkMTcw'
    'NQYDVQQDEy5TZWN0aWdvIFB1YmxpYyBTZXJ2ZXIgQXV0aGVudGljYXRpb24gQ0EgRFYgRTM2'
    'MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEaKGnbAUnBYljHDmn/yUhxe3TLxKYuyzc9VXo'
    'SaCEV5F73Fhfa/Si/RMsmwTFW3R9s7J6JpYZFmu4do3vk/Vgl6OCAYEwggF9MB8GA1UdIwQY'
    'MBaAFNEi2kxZ8UtfJjiqndbu6w3D+6lhMB0GA1UdDgQWBBQXmagEwW/kLXCoChA9A9PpGrgm'
    'YzAOBgNVHQ8BAf8EBAMCAYYwEgYDVR0TAQH/BAgwBgEB/wIBADAdBgNVHSUEFjAUBggrBgEF'
    'BQcDAQYIKwYBBQUHAwIwGwYDVR0gBBQwEjAGBgRVHSAAMAgGBmeBDAECATBUBgNVHR8ETTBL'
    'MEmgR6BFhkNodHRwOi8vY3JsLnNlY3RpZ28uY29tL1NlY3RpZ29QdWJsaWNTZXJ2ZXJBdXRo'
    'ZW50aWNhdGlvblJvb3RFNDYuY3JsMIGEBggrBgEFBQcBAQR4MHYwTwYIKwYBBQUHMAKGQ2h0'
    'dHA6Ly9jcnQuc2VjdGlnby5jb20vU2VjdGlnb1B1YmxpY1NlcnZlckF1dGhlbnRpY2F0aW9u'
    'Um9vdEU0Ni5wN2MwIwYIKwYBBQUHMAGGF2h0dHA6Ly9vY3NwLnNlY3RpZ28uY29tMAoGCCqG'
    'SM49BAMDA2cAMGQCMFsKnBQDh64l+v+aUYWjDCJKQMxHUUGmcwAYDIjJ9pbRYItMCIx5xu0o'
    'Ub6sIfTXqQIwPddcsDE4KdeLu1hJdpHgdLvsHAK3vygyLGujMU9xBJCDackRT93VHEE0gppg'
    'NqdV',
  ),
  base64.decode(
    'MIIDRjCCAsugAwIBAgIQGp6v7G3o4ZtcGTFBto2Q3TAKBggqhkjOPQQDAzCBiDELMAkGA1UE'
    'BhMCVVMxEzARBgNVBAgTCk5ldyBKZXJzZXkxFDASBgNVBAcTC0plcnNleSBDaXR5MR4wHAYD'
    'VQQKExVUaGUgVVNFUlRSVVNUIE5ldHdvcmsxLjAsBgNVBAMTJVVTRVJUcnVzdCBFQ0MgQ2Vy'
    'dGlmaWNhdGlvbiBBdXRob3JpdHkwHhcNMjEwMzIyMDAwMDAwWhcNMzgwMTE4MjM1OTU5WjBf'
    'MQswCQYDVQQGEwJHQjEYMBYGA1UEChMPU2VjdGlnbyBMaW1pdGVkMTYwNAYDVQQDEy1TZWN0'
    'aWdvIFB1YmxpYyBTZXJ2ZXIgQXV0aGVudGljYXRpb24gUm9vdCBFNDYwdjAQBgcqhkjOPQIB'
    'BgUrgQQAIgNiAAR2+pmpbiDt+dd34wc7qNs9Xzjoq1WmVk/WSOrsfy2qw7LFeeyZYX8QeccC'
    'WvkEN/U0NSt3zn8gj1KjAIns1aeibVvjS5KToID1AZTc8GgHHs3u/iVStSBDHBv+6xnOQ6Oj'
    'ggEgMIIBHDAfBgNVHSMEGDAWgBQ64QmG1M8ZwpZ2dEl23OA1xmNjmjAdBgNVHQ4EFgQU0SLa'
    'TFnxS18mOKqd1u7rDcP7qWEwDgYDVR0PAQH/BAQDAgGGMA8GA1UdEwEB/wQFMAMBAf8wHQYD'
    'VR0lBBYwFAYIKwYBBQUHAwEGCCsGAQUFBwMCMBEGA1UdIAQKMAgwBgYEVR0gADBQBgNVHR8E'
    'STBHMEWgQ6BBhj9odHRwOi8vY3JsLnVzZXJ0cnVzdC5jb20vVVNFUlRydXN0RUNDQ2VydGlm'
    'aWNhdGlvbkF1dGhvcml0eS5jcmwwNQYIKwYBBQUHAQEEKTAnMCUGCCsGAQUFBzABhhlodHRw'
    'Oi8vb2NzcC51c2VydHJ1c3QuY29tMAoGCCqGSM49BAMDA2kAMGYCMQCMCyBit99vX2ba6xEk'
    'De+YO7vC0twjbkv9PKpqGGuZ61JZryjFsp+DFpEclCVy4noCMQCwvZDXD/m2Ko1HA5Bkmz7Y'
    'QOFAiNDD49IWa2wdT7R3DtODaSXH/BiXv8fwB9su4tU=',
  ),
];
