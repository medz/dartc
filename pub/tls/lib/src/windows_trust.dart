/// Whom Windows trusts.
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'failure.dart';

/// Whether the program can start isolates. A library that dartc compiles cannot.
const _hasOthers = bool.fromEnvironment('dartc.isolates', defaultValue: true);

/// Asks the system whether [certificates], that of the server [host] first, or of
/// a client if that is null, are to be trusted at the time [now].
///
/// Windows loads a root only when somebody needs it. That can take long, so it
/// happens in an isolate if there can be one, and only if no root is there.
FutureOr<TlsFailure?> judgeByWindows(
  List<Uint8List> certificates,
  String? host,
  int now,
) {
  final (:failure, :lacksRoot) = _judge(certificates, host, now, loads: false);
  if (!lacksRoot) return failure;
  TlsFailure? judge() => _judge(certificates, host, now, loads: true).failure;
  return _hasOthers ? Isolate.run(judge) : judge();
}

/// Why the system does not trust the other side, if so, and whether it might after
/// it [loads] a root. It never loads what the server left out.
({TlsFailure? failure, bool lacksRoot}) _judge(
  List<Uint8List> certificates,
  String? host,
  int now, {
  required bool loads,
}) {
  final memory = _Memory(certificates, host);
  var store = 0, leaf = 0, chain = 0;
  try {
    store = _openStore(2, 0, 0, 0, 0);
    if (store == 0) throw _failure(_lastError());
    leaf = memory.addAll(certificates, store);
    chain = memory.chainOf(leaf, store, now, loads: loads);
    final wrong = Pointer<Uint32>.fromAddress(chain + 4).value;
    return (
      failure: switch (memory.check(chain)) {
        // Something may be wrong that no rule for TLS names.
        0 when wrong == 0 => null,
        0 => TlsFailure(
          .certificateUnknown,
          'The system does not trust the certificate: '
          'status 0x${wrong.toRadixString(16)}.',
        ),
        final code => _failure(code),
      },
      lacksRoot: wrong & _lacksRoot != 0 && wrong & _isDistrusted == 0,
    );
  } on TlsFailure catch (failure) {
    return (failure: failure, lacksRoot: false);
  } finally {
    if (chain != 0) _freeChain(chain);
    if (leaf != 0) _freeCertificate(leaf);
    if (store != 0) _closeStore(store, 0);
    _free(memory.address);
  }
}

/// Memory for what the functions of the system take and give: structures in the
/// first words, then the name of the server, then a certificate.
final class _Memory._(
  final int address,
  final int _certificate,
  int size,
  final String? _host,
) {
  factory(List<Uint8List> certificates, String? host) {
    final certificate = _texts + ((host?.length ?? 0) + 1) * 2;
    final size = certificates.fold(
      certificate,
      (size, it) => max(size, certificate + it.length),
    );
    final address = _allocate(0x40, size);
    if (address == 0) throw const TlsFailure(.internalError, 'No memory.');
    return _Memory._(address, certificate, size, host);
  }

  final _bytes = Pointer<Uint8>.fromAddress(address).asTypedList(size);
  late final _words = Int64List.sublistView(_bytes, 0, _texts);
  late final _halves = Uint32List.sublistView(_bytes, 0, _texts);

  /// Puts [certificates] in [store], and gives the first one there.
  int addAll(List<Uint8List> certificates, int store) {
    var first = 0;
    for (final (i, bytes) in certificates.indexed) {
      _bytes.setAll(_certificate, bytes);
      final place = i == 0 ? address : 0;
      final isAdded = _add(
        store,
        1,
        address + _certificate,
        bytes.length,
        4,
        place,
      );
      if (i > 0) continue;
      if (isAdded == 0) {
        throw const TlsFailure(
          .badCertificate,
          'The system cannot read the certificate.',
        );
      }
      first = _words[0];
    }
    return first;
  }

  /// The way from [leaf] to a root, by what is in [store] and in the system.
  int chainOf(int leaf, int store, int now, {required bool loads}) {
    // A CERT_CHAIN_PARA that asks for one use, that of servers or clients.
    _words[1] = 32;
    _words[2] = 0;
    _words[3] = 1;
    _words[4] = address + 5 * 8;
    _words[5] = address + 24 * 8;
    _bytes.setAll(
      24 * 8,
      '1.3.6.1.5.5.7.3.${_host == null ? 2 : 1}\x00'.codeUnits,
    );
    // Times count tenths of microseconds from the start of 1601.
    _words[6] = (now + 11644473600000000) * 10;
    final isFound = _find(
      0,
      leaf,
      address + 6 * 8,
      store,
      address + 8,
      loads ? _onlySent : _onlySent | _onlyKnown,
      0,
      address,
    );
    if (isFound == 0) throw _failure(_lastError());
    return _words[0];
  }

  /// What is wrong with [chain] for the other side, or 0.
  int check(int chain) {
    // An SSL_EXTRA_CERT_CHAIN_POLICY_PARA about that side, in what is a
    // CERT_CHAIN_POLICY_PARA, and a CERT_CHAIN_POLICY_STATUS for the answer.
    _halves[2] = 24;
    _halves[3] = _host == null ? 1 : 2;
    _words[2] = _words[3] = 0;
    if (_host case final host?) {
      _words[3] = address + _texts;
      Uint16List.sublistView(
        _bytes,
        _texts,
        _texts + host.length * 2,
      ).setAll(0, host.codeUnits);
    }
    _words[4] = 16;
    _words[5] = address + 8;
    _words[6] = 24;
    _words[7] = _words[8] = 0;
    if (_check(4, chain, address + 4 * 8, address + 6 * 8) == 0) {
      throw _failure(_lastError());
    }
    return _halves[13];
  }
}

/// What the system may not load for a chain: what others sign with, or anything.
const _onlySent = 0x2000, _onlyKnown = 0x4;

/// What can be wrong with a chain: its last certificate is no root that the
/// system knows or has no signer, or somebody said that one is not trusted.
const _lacksRoot = 0x20 | 0x10000, _isDistrusted = 0x4000000;

/// Where the name of the server begins in a [_Memory].
const _texts = 27 * 8;

/// What the system says with [code], one of those in `winerror.h`.
TlsFailure _failure(int code) => switch (code) {
  0x800b0101 => const TlsFailure(
    .certificateExpired,
    'The system says that a certificate has expired.',
  ),
  0x800b0109 || 0x800b010a => const TlsFailure(
    .unknownCa,
    'The system trusts no root that signed the certificate.',
  ),
  0x800b010c => const TlsFailure(
    .certificateRevoked,
    'The system says that a certificate was revoked.',
  ),
  0x800b010f => const TlsFailure(
    .badCertificate,
    'The system says that the certificate is for another host.',
  ),
  _ => TlsFailure(
    .certificateUnknown,
    'The system does not trust the certificate: '
    'error 0x${code.toRadixString(16)}.',
  ),
};

final _kernel = DynamicLibrary.open('kernel32.dll');

/// The one of the system, not one of that name beside the program.
final _crypt = DynamicLibrary.open(_systemPath('crypt32.dll'));

String _systemPath(String name) {
  const size = 1 << 15;
  final memory = _allocate(0, size * 2);
  if (memory == 0) throw const TlsFailure(.internalError, 'No memory.');
  try {
    final text = Pointer<Uint16>.fromAddress(memory);
    final length = _systemDirectory(memory, size);
    return '${String.fromCharCodes(text.asTypedList(length))}\\$name';
  } finally {
    _free(memory);
  }
}

final _allocate = _kernel
    .lookupFunction<IntPtr Function(Uint32, IntPtr), int Function(int, int)>(
      'LocalAlloc',
    );
final _free = _kernel
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>('LocalFree');
final _lastError = _kernel.lookupFunction<Uint32 Function(), int Function()>(
  'GetLastError',
);
final _systemDirectory = _kernel
    .lookupFunction<Uint32 Function(IntPtr, Uint32), int Function(int, int)>(
      'GetSystemDirectoryW',
    );

final _openStore = _crypt
    .lookupFunction<
      IntPtr Function(IntPtr, Uint32, IntPtr, Uint32, IntPtr),
      int Function(int, int, int, int, int)
    >('CertOpenStore');
final _closeStore = _crypt
    .lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>(
      'CertCloseStore',
    );
final _add = _crypt
    .lookupFunction<
      Int32 Function(IntPtr, Uint32, IntPtr, Uint32, Uint32, IntPtr),
      int Function(int, int, int, int, int, int)
    >('CertAddEncodedCertificateToStore');
final _freeCertificate = _crypt
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'CertFreeCertificateContext',
    );
final _find = _crypt
    .lookupFunction<
      Int32 Function(
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        Uint32,
        IntPtr,
        IntPtr,
      ),
      int Function(int, int, int, int, int, int, int, int)
    >('CertGetCertificateChain');
final _freeChain = _crypt
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'CertFreeCertificateChain',
    );
final _check = _crypt
    .lookupFunction<
      Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int)
    >('CertVerifyCertificateChainPolicy');
