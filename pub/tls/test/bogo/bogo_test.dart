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

  final failed = all('FAIL'),
      expected = {for (final names in _differences.values) ...names};
  for (final name in failed.difference(expected)) {
    final at = output.indexOf('FAILED ($name)');
    printOnFailure(output.substring(at).split('\nUNIMPLEMENTED').first);
  }
  expect(failed, expected);
  // The others ask for what the client does not have, among it older versions,
  // or are for servers.
  expect(all('PASS').length, greaterThanOrEqualTo(200));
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
const _differences = {
  'TLS 1.2 is not there yet.': [
    'Downgrade-TLS1-Client-TLS',
    'Downgrade-TLS11-Client-TLS',
    'Downgrade-TLS12-Client-TLS',
    'MinimumVersion-Client-TLS1-TLS1-TLS',
    'MinimumVersion-Client-TLS1-TLS11-TLS',
    'MinimumVersion-Client-TLS1-TLS12-TLS',
    'MinimumVersion-Client-TLS11-TLS11-TLS',
    'MinimumVersion-Client-TLS11-TLS12-TLS',
    'MinimumVersion-Client-TLS12-TLS12-TLS',
    'NoSSL3-Client-Unsolicited',
  ],
  'A server says this only to who offers TLS 1.2.': [
    'EMS-Forbidden-TLS13',
    'RenegotiationInfo-Forbidden-TLS13',
  ],
  'The version of a record says nothing (RFC 9846, 5.1).': [
    'CheckRecordVersion-TLS13',
  ],
  'Another alert is right (RFC 9846, 4.2.3, 4.3, 5 and 6.2).': [
    // A compression, which there is none of.
    'TLS13-HRR-InvalidCompressionMethod',
    // What reads well and makes no sense, such as the same extension twice.
    'DuplicateExtensionClient-TLS-TLS13',
    // An extension that is known, in a wrong message.
    'EncryptedExtensionsWithKeyShare-TLS13',
    // A certificate that is not one.
    'GarbageCertificate-Client-TLS13',
    // A record that should be protected.
    'UnencryptedEncryptedExtensions',
  ],
  'The key of the certificate is refused before its signature.': [
    'Client-VerifyDefault-ECDSA_P521_SHA512-TLS13',
    'Client-VerifyDefault-Ed25519-TLS13',
    'Ed25519DefaultDisable-NoAccept',
  ],
  'ML-DSA and ML-KEM are not there.': [
    'Client-VerifyDefault-ML-DSA-44-TLS13',
    'Client-VerifyDefault-ML-DSA-65-TLS13',
    'Client-VerifyDefault-ML-DSA-87-TLS13',
    'PostQuantumEnabledByDefaultInClients',
  ],
  'Nobody can turn off a group or a kind of signature.': [
    'DisabledCurve-HelloRetryRequest-TLS13',
    'VerifyPreferences-Enforced',
    'VerifyPreferences-NoCommonAlgorithms',
  ],
  'Any other alert than two ends the connection, without an answer '
      '(RFC 9846, 6).': [
    'SendBogusAlertType',
    'SendWarningAlerts-TLS13',
  ],
  'No session is resumed, so tickets are ignored (RFC 9846, 4.7.1).': [
    'SendEmptySessionTicket-TLS13',
    'TLS13-Client-EmptyTicketFlags',
    'TLS13-Client-NonminimalTicketFlags',
    'TLS13-DuplicateTicketEarlyDataSupport',
  ],
  'The client has no certificate, so it ignores which ones a server wants '
      '(RFC 9846, 4.3).': [
    'ExtensionTrailingData-CertificateAuthorities-Client-TLS-TLS13',
    'ExtensionTrailingData-SignatureAlgorithms-Client-TLS-TLS13',
    'RejectEmptyCertificateAuthorities-Client-TLS-TLS13',
  ],
  'Empty texts may hide how much is sent (RFC 9846, 5.1), and each costs the '
      'server as much.': [
    'SendEmptyRecords',
    'SendEmptyRecords-Async',
  ],
  'The limit is higher.': ['SendUserCanceledAlerts-TooMany-TLS13'],
};
