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

/// What a server says to a client that is too new for it.
const _isOlder = 'client did not offer any supported protocol versions';

void main() {
  test('the servers of BoGo', () async {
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

  /// What the servers say of the case [name].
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
      if (!reportOf(name).contains(_isOlder)) name,
  };
  final expected = {for (final names in _differences.values) ...names};
  failed.difference(expected).map(reportOf).forEach(printOnFailure);
  expect(failed, expected);
  // The others ask for what the client does not have, or are for servers.
  expect(all('PASS').length, greaterThanOrEqualTo(540));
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

/// The directories of BoringSSL that its servers consist of.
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

/// What the client has to print for each error that a case in [runner] expects.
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
  'The client declines another handshake and goes on (RFC 5246, 7.4.1.1).': [
    'Renegotiate-Client-Forbidden-1',
    'Renegotiate-Client-NoIgnore',
  ],
  'This sign of an old JDK is in no standard.': [
    'Client-RejectJDK11DowngradeRandom',
  ],
  'The version of a record says nothing (RFC 9846, 5.1).': [
    'CheckRecordVersion-TLS13',
  ],
  'Another alert is right (RFC 9846, 4.2.3, 4.3, 5 and 6.2).': [
    // A compression, which there is none of.
    'TLS13-HRR-InvalidCompressionMethod',
    // What reads well and makes no sense, such as the same extension twice.
    'DuplicateExtensionClient-TLS-TLS12',
    'DuplicateExtensionClient-TLS-TLS13',
    // An extension that is known, in a wrong message.
    'EncryptedExtensionsWithKeyShare-TLS13',
    // A certificate that is not one.
    'GarbageCertificate-Client-TLS12',
    'GarbageCertificate-Client-TLS13',
    // A record that should be protected.
    'UnencryptedEncryptedExtensions',
  ],
  'The key of the certificate is refused before its signature.': [
    'Client-VerifyDefault-ECDSA_P521_SHA512-TLS13',
    'Client-VerifyDefault-Ed25519-TLS12',
    'Client-VerifyDefault-Ed25519-TLS13',
    'Client-VerifyDefault-ML-DSA-44-TLS12',
    'Client-VerifyDefault-ML-DSA-65-TLS12',
    'Client-VerifyDefault-ML-DSA-87-TLS12',
    'Ed25519DefaultDisable-NoAccept',
  ],
  'ML-DSA and ML-KEM are not there.': [
    'Client-VerifyDefault-ML-DSA-44-TLS13',
    'Client-VerifyDefault-ML-DSA-65-TLS13',
    'Client-VerifyDefault-ML-DSA-87-TLS13',
    'PostQuantumEnabledByDefaultInClients',
  ],
  'Nobody can turn off a group or a kind of signature.': [
    'CheckLeafCurve',
    'DisabledCurve-HelloRetryRequest-TLS13',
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
  'Nobody can choose the kind of signature that the client makes.': [
    'Client-Sign-Negotiate-ECDSA_P384_SHA384-TLS12',
    for (final hash in ['256', '384', '512'])
      'Client-Sign-Negotiate-RSA_PKCS1_SHA$hash-TLS12',
    for (final hash in ['384', '512'])
      for (final version in ['12', '13'])
        'Client-Sign-Negotiate-RSA_PSS_SHA$hash-TLS$version',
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
  ],
};
