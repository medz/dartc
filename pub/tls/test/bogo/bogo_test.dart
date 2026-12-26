@Tags(['bogo'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// The commit of BoringSSL whose cases these are.
const _commit = '9ad24e37bd811266de61a78e96e79b115c74ce1a';
const _source = 'https://boringssl.googlesource.com/boringssl';

/// The failure of TLS that `shim.dart` prints. An error of another kind lacks
/// this.
const _failure = 'TlsFailure:';

/// What each side says to one that speaks only versions before TLS 1.2.
const _isOlder = [
  'client did not offer any supported protocol versions',
  'The client speaks no version of TLS that the server does.',
];

void main() {
  test('the other sides of BoGo', () async {
    final work = Directory('.dart_tool/bogo/$_commit').absolute;
    final runner = '${work.path}/source/ssl/test/runner';
    final program = '${work.path}/runner', shim = '${work.path}/shim';
    if (!File(program).existsSync()) await _build(work, runner, program);
    await _run('dart', [
      'compile',
      'exe',
      'test/bogo/shim.dart',
      '--output',
      shim,
    ]);
    final configuration = File('${work.path}/configuration.json')
      ..writeAsStringSync(jsonEncode({'ErrorMap': _errors(runner)}));
    final report = File('${work.path}/report.json');
    if (report.existsSync()) report.deleteSync();
    final result = await Process.run(program, [
      ...['-shim-path', shim, '-shim-config', configuration.path],
      ...['-json-output', report.path, '-allow-unimplemented'],
    ], workingDirectory: runner);
    expect(report.existsSync(), isTrue, reason: '${result.stderr}');
    _judge(report, '${result.stdout}');
  });
}

/// Compares the [report] with what is expected. The [output] says more.
void _judge(File report, String output) {
  final cases =
      (jsonDecode(report.readAsStringSync()) as Map<String, Object?>)['tests']!
          as Map<String, Object?>;
  Set<String> all(String result) => {
    for (final MapEntry(key: name, :value) in cases.entries)
      if ((value! as Map<String, Object?>)['actual'] == result) name,
  };

  /// What BoGo says of the case [name].
  String reportOf(String name) {
    final at = output.indexOf('FAILED ($name)');
    return output
        .substring(at)
        .split(RegExp(r'\n(?:PASSED|FAILED|UNIMPLEMENTED) \('))
        .first;
  }

  // Many cases are there for each version, also for those before TLS 1.2.
  final failed = {
    for (final name in all('FAIL'))
      if (!_isOlder.any(reportOf(name).contains)) name,
  };
  final expected = {for (final names in _differences.values) ...names};
  failed.difference(expected).map(reportOf).forEach(printOnFailure);
  expect(failed, expected);
  // The others ask for what this package does not have.
  expect(all('PASS').length, greaterThanOrEqualTo(985));
}

/// Fetches the source below [work], and builds what is in [runner] of it.
Future<void> _build(Directory work, String runner, String program) async {
  if (work.existsSync()) work.deleteSync(recursive: true);
  final source = Directory('${work.path}/source')..createSync(recursive: true);
  Future<void> git(List<String> arguments) =>
      _run('git', ['-C', source.path, ...arguments]);
  await git(['init', '--quiet']);
  await git(['sparse-checkout', 'set', ..._parts]);
  await git([
    ...['fetch', '--quiet', '--depth=1', '--filter=blob:none'],
    ...[_source, _commit],
  ]);
  // The rest comes from where a remote is.
  await git(['checkout', '--quiet', 'FETCH_HEAD']);
  await _run('go', ['test', '-c', '-o', program], directory: runner);
}

/// The directories of BoringSSL that BoGo consists of.
const _parts = ['ssl/test', 'crypto/internal', 'util/testresult'];

Future<void> _run(
  String executable,
  List<String> arguments, {
  String? directory,
}) async {
  final result = await Process.run(
    executable,
    arguments,
    workingDirectory: directory,
  );
  if (result.exitCode != 0) {
    throw StateError(
      '$executable ${arguments.join(' ')}: ${result.stdout}${result.stderr}',
    );
  }
}

/// What a side has to print for each error that a case in [runner] expects.
/// Its own words are not those of BoringSSL. The alerts are compared anyway.
Map<String, List<String>> _errors(String runner) => {
  '': [_failure],
  for (final file in Directory(runner).listSync().whereType<File>())
    if (file.path.endsWith('.go'))
      for (final error in RegExp(
        r'":[A-Z0-9_]+:"|(?<=expectedError:\s*)"[^"\n]*"',
      ).allMatches(file.readAsStringSync()))
        jsonDecode(error[0]!) as String: [_failure],
};

/// The cases that end otherwise here, and why.
final _differences = {
  'The server has no version or no cipher that the client has.': [
    'Downgrade-TLS1-Client-TLS',
    'Downgrade-TLS11-Client-TLS',
    'MaxCBCPadding',
    'MinimumVersion-Client-TLS1-TLS1-TLS',
    'MinimumVersion-Client-TLS1-TLS11-TLS',
    'MinimumVersion-Client-TLS11-TLS11-TLS',
    'MinimumVersion-Client2-TLS1-TLS1-TLS',
    'MinimumVersion-Client2-TLS1-TLS11-TLS',
    'MinimumVersion-Client2-TLS11-TLS11-TLS',
    'NoSSL3-Client-Unsolicited',
    'RSAKeyUsage-Client-WantEncipherment-GotEnciphermentTLS12',
    'TLS-TLS12-ECDHE_ECDSA_WITH_AES_128_CBC_SHA-LargeRecord',
    'TLS-TLS12-ECDHE_ECDSA_WITH_AES_128_CBC_SHA256-LargeRecord',
    'TLS-TLS12-ECDHE_ECDSA_WITH_AES_256_CBC_SHA-LargeRecord',
    'TLS-TLS12-ECDHE_RSA_WITH_AES_128_CBC_SHA-LargeRecord',
    'TLS-TLS12-ECDHE_RSA_WITH_AES_128_CBC_SHA256-LargeRecord',
    'TLS-TLS12-ECDHE_RSA_WITH_AES_256_CBC_SHA-LargeRecord',
    'TLS-TLS12-RSA_WITH_AES_128_CBC_SHA-LargeRecord',
    'TLS-TLS12-RSA_WITH_AES_128_GCM_SHA256-LargeRecord',
    'TLS-TLS12-RSA_WITH_AES_256_CBC_SHA-LargeRecord',
    'TLS-TLS12-RSA_WITH_AES_256_GCM_SHA384-LargeRecord',
  ],
  'The client has no cipher, no group or no kind of signature that the server '
      'has. Ciphers without forward secrecy and SHA-1 are not there '
      '(RFC 9325, 4.1).': [
    for (final way in [
      '',
      '-ImplicitHandshake',
      '-PackHandshake',
      '-SplitHandshakeRecords',
    ]) ...['Basic-Server-RSA-TLS-Async$way', 'Basic-Server-RSA-TLS-Sync$way'],
    'EmptyExtensions-ClientHello-TLS12',
    'NoCommonCurves',
    'NoCommonSignatureAlgorithms-TLS12-Fallback',
    'OmitExtensions-ClientHello-TLS12',
    'Resume-Server-CipherNotPreferred',
    'Server-SignDefault-ECDSA_SHA1-TLS12',
    'Server-SignDefault-RSA_PKCS1_SHA1-TLS12',
    'ServerAuth-SHA1-Fallback-ECDSA',
    'ServerAuth-SHA1-Fallback-RSA',
  ],
  'A client of TLS 1.2 that does not say which groups it knows may know any '
      '(RFC 8422, 4).': [
    'NoSupportedCurves',
  ],
  'A server takes the key that the client sent, rather than ask for a better '
      'one.': [
    'SendHelloRetryRequest-2-TLS13',
  ],
  'The server ignores extensions that it has no use for (RFC 9846, 4.2).': [
    'DuplicateCertCompressionExt-TLS12',
    'DuplicateCertCompressionExt-TLS13',
    'ExtensionTrailingData-CertificateAuthorities-Server-TLS-TLS13',
    'ExtensionTrailingData-ServerName-Server-TLS-TLS12',
    'ExtensionTrailingData-ServerName-Server-TLS-TLS13',
    'ExtensionTrailingData-TrustAnchors-ClientHello-Server-TLS-TLS13',
    'PAKE-Extension-Duplicate',
    'RejectEmptyCertificateAuthorities-Server-TLS-TLS13',
    'ServerCertificateType-Server-RejectsDefaultOnly-TLS12',
    'ServerCertificateType-Server-RejectsDefaultOnly-TLS13',
    'TLS-ECH-Server-ECHInner',
    'TLS-ECH-Server-ECHInner-HelloRetryRequest',
    'TLS-ECH-Server-ECHInner-NotEmpty',
    'TrustAnchors-Empty-ClientHello',
    'TrustAnchors-NonMinimalComponent-ClientHello',
    'TrustAnchors-TooLong-ClientHello',
    'TrustAnchors-TruncatedComponent-ClientHello',
  ],
  'A server of TLS 1.2 has to say that it does not confuse connections '
      '(RFC 9325, 3.5).': [
    'EmptyExtensions-ServerHello-TLS12',
    'OmitExtensions-ServerHello-TLS12',
  ],
  'What comes after the end of this side can still be read (RFC 9846, 6.1, and '
      'RFC 5246, 7.2.1).': [
    for (final way in ['', '-PackHandshake', '-SplitHandshakeRecords']) ...[
      'Shutdown-Shim-ApplicationData-TLS-Async$way',
      'Shutdown-Shim-ApplicationData-TLS-Sync$way',
    ],
  ],
  'A wish for a handshake is ignored while there is one (RFC 5246, 7.4.1.1).': [
    'StrayHelloRequest',
    'StrayHelloRequest-Packed',
  ],
  'Either side declines another handshake and goes on (RFC 5246, 7.2.2 and '
      '7.4.1.1).': [
    'Renegotiate-Client-Forbidden-1',
    'Renegotiate-Client-NoIgnore',
    'Renegotiate-Server-Forbidden',
  ],
  'This sign of an old JDK is in no standard.': [
    'Client-RejectJDK11DowngradeRandom',
  ],
  'The version of a record says nothing (RFC 9846, 5.1).': [
    'CheckRecordVersion-TLS13',
    'GarbageInitialRecordVersion-TLS12',
    'GarbageInitialRecordVersion-TLS13',
  ],
  'Another alert is right (RFC 9846, 4.2.3, 4.3, 5 and 6.2).': [
    // A compression, which there is none of.
    'TLS13-HRR-InvalidCompressionMethod',
    // What reads well and makes no sense, such as the same extension twice.
    'DuplicateExtensionClient-TLS-TLS12',
    'DuplicateExtensionClient-TLS-TLS13',
    for (final version in ['1', '11', '12', '13'])
      'DuplicateExtensionServer-TLS-TLS$version',
    // An extension that is known, in a wrong message.
    'EncryptedExtensionsWithKeyShare-TLS13',
    // A certificate that is not one.
    'GarbageCertificate-Client-TLS12',
    'GarbageCertificate-Client-TLS13',
    'GarbageCertificate-Server-TLS12',
    'GarbageCertificate-Server-TLS13',
    // A record that should be protected.
    'UnencryptedEncryptedExtensions',
  ],
  'The key of the certificate is refused before its signature.': [
    for (final side in ['Client', 'Server']) ...[
      '$side-VerifyDefault-ECDSA_P521_SHA512-TLS13',
      '$side-VerifyDefault-Ed25519-TLS12',
      '$side-VerifyDefault-Ed25519-TLS13',
      for (final size in ['44', '65', '87'])
        '$side-VerifyDefault-ML-DSA-$size-TLS12',
    ],
    'Ed25519DefaultDisable-NoAccept',
  ],
  'ML-DSA is not there.': [
    for (final side in ['Client', 'Server'])
      for (final size in ['44', '65', '87'])
        '$side-VerifyDefault-ML-DSA-$size-TLS13',
  ],
  'Nobody can turn off a group or a kind of signature, or choose which keys '
      'a client offers.': [
    'CheckLeafCurve',
    'DisabledCurve-HelloRetryRequest-TLS13',
    'JustConfiguringMLKEMWorks-X25519MLKEM768',
    'MLKEMKeyShareIncludedSecond-X25519MLKEM768',
    'MLKEMKeyShareIncludedThird-X25519MLKEM768',
    'UnsupportedCurve',
    'VerifyPreferences-Enforced',
    'VerifyPreferences-NoCommonAlgorithms',
  ],
  'Any other alert than two ends the connection, without an answer '
      '(RFC 9846, 6).': [
    'SendBogusAlertType',
    'SendWarningAlerts-TLS13',
  ],
  'No session is resumed. So no server of TLS 1.2 sends a ticket, and those of '
      'TLS 1.3 are ignored (RFC 9846, 4.7.1).': [
    'SendEmptySessionTicket-TLS13',
    'SkipNewSessionTicket',
    'TLS13-Client-EmptyTicketFlags',
    'TLS13-Client-NonminimalTicketFlags',
    'TLS13-DuplicateTicketEarlyDataSupport',
    'TrailingMessageData-NewSessionTicket-TLS',
    'WrongMessageType-NewSessionTicket-TLS',
  ],
  'The client has one certificate, so it ignores whose ones a server wants '
      '(RFC 9846, 4.3).': [
    'ExtensionTrailingData-CertificateAuthorities-Client-TLS-TLS13',
    'RejectEmptyCertificateAuthorities-Client-TLS-TLS13',
  ],
  'A client without a certificate that fits says so and goes on '
      '(RFC 9846, 4.5.2).': [
    'CheckClientCertificateTypes',
    for (final hash in ['256', '384', '512']) ...[
      'Client-Sign-RSA_PKCS1_SHA$hash-TLS13',
      'Client-SignDefault-RSA_PKCS1_SHA$hash-TLS13',
    ],
    for (final version in ['12', '13']) ...[
      'Client-SignDefault-ECDSA_SHA1-TLS$version',
      'Client-SignDefault-RSA_PKCS1_SHA1-TLS$version',
      'Client-SignDefault-RSA_PKCS1_SHA256_LEGACY-TLS$version',
    ],
    'ClientAuth-NoFallback-ECDSA',
    'ClientAuth-NoFallback-RSA',
    'ClientAuth-NoFallback-TLS13',
    'NoCommonAlgorithms',
    'NoCommonAlgorithms-TLS13',
  ],
  'Nobody can choose the kind of signature that a side makes.': [
    for (final side in ['Client', 'Server']) ...[
      '$side-Sign-Negotiate-ECDSA_P384_SHA384-TLS12',
      for (final hash in ['256', '384', '512'])
        '$side-Sign-Negotiate-RSA_PKCS1_SHA$hash-TLS12',
      for (final hash in ['384', '512'])
        for (final version in ['12', '13'])
          '$side-Sign-Negotiate-RSA_PSS_SHA$hash-TLS$version',
    ],
  ],
  'Empty texts may hide how much is sent (RFC 9846, 5.1), and each costs the '
      'server as much.': [
    'AlternateTooManyEmptyRecordsAndWarningAlerts',
    'SendEmptyRecords',
    'SendEmptyRecords-Async',
  ],
  'The limit is higher.': [
    'AlternateEmptyRecordsAndTooManyWarningAlerts',
    'SendUserCanceledAlerts-TooMany-TLS13',
    'SendWarningAlerts-TooMany',
    'SendWarningAlerts-TooMany-Async',
    'SkipEarlyData-TooMuchData-TLS13',
  ],
};
