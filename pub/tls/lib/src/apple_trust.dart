/// Whom macOS and iOS trust.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'failure.dart';

/// Asks the system whether [certificates], that of the server [host] first, or of
/// a client if that is null, are to be trusted at the time [now].
///
/// It does not load what the server left out, so this waits for no other
/// server.
TlsFailure? judgeByApple(
  List<Uint8List> certificates,
  String? host,
  DateTime now,
) {
  final objects = <int>[];
  int keep(int object) {
    if (object == 0) throw const TlsFailure(.internalError, 'No memory.');
    objects.add(object);
    return object;
  }

  int array(List<int> values) => _inMemory(values.length * 8, (memory) {
    memory.cast<Int64>().asTypedList(values.length).setAll(0, values);
    return keep(_newArray(0, memory.address, values.length, _keeps.address));
  });
  int certificate(Uint8List bytes) => _withBytes(bytes, (memory) {
    return _newCertificate(0, keep(_newData(0, memory.address, bytes.length)));
  });

  try {
    final known = [
      for (final bytes in certificates)
        if (certificate(bytes) case final it when it != 0) keep(it) else 0,
    ];
    if (known.first == 0) {
      return const TlsFailure(
        .badCertificate,
        'The system cannot read the certificate.',
      );
    }
    final name = host == null
        ? 0
        : _withBytes(
            utf8.encode(host),
            (memory) =>
                keep(_newText(0, memory.address, host.length, _utf8, 0)),
          );
    final policy = keep(_newPolicy(host == null ? 0 : 1, name));
    // Dates count from the start of 2001.
    final seconds = now.millisecondsSinceEpoch / 1000 - 978307200;
    return _inMemory(8, (memory) {
      final place = memory.cast<Int64>();
      final chain = array([...known.where((it) => it != 0)]);
      final code = _newTrust(chain, policy, place.address);
      if (code != 0) return _failure(code);
      final trust = keep(place.value);
      for (final code in [
        _setDate(trust, keep(_newDate(0, seconds))),
        _setLoads(trust, 0),
      ]) {
        if (code != 0) return _failure(code);
      }
      place.value = 0;
      if (_evaluate(trust, place.address) != 0) return null;
      final error = place.value;
      if (error == 0) return _failure(0);
      keep(error);
      return _failure(_codeOf(error), _text(keep(_describe(error))));
    });
  } finally {
    objects.forEach(_release);
  }
}

/// What the system says with [code], one of those in `SecBase.h`.
TlsFailure _failure(int code, [String? reason]) => TlsFailure(switch (code) {
  -67818 || -67819 => .certificateExpired,
  -67820 => .certificateRevoked,
  -67602 => .badCertificate,
  -67843 || -25318 => .unknownCa,
  _ => .certificateUnknown,
}, 'The system does not trust the certificate: ${reason ?? 'error $code'}.');

String _text(int text) => _inMemory(1024, (memory) {
  if (_copyText(text, memory.address, 1024, _utf8) == 0) return 'no reason';
  final bytes = memory.asTypedList(1024);
  return utf8.decode(bytes.sublist(0, bytes.indexOf(0)));
});

T _withBytes<T>(Uint8List bytes, T Function(Pointer<Uint8> memory) use) =>
    _inMemory(bytes.length, (memory) {
      memory.asTypedList(bytes.length).setAll(0, bytes);
      return use(memory);
    });

T _inMemory<T>(int size, T Function(Pointer<Uint8> memory) use) {
  final memory = _allocate(0, size, 0);
  if (memory == 0) throw const TlsFailure(.internalError, 'No memory.');
  try {
    return use(.fromAddress(memory));
  } finally {
    _free(0, memory);
  }
}

const _utf8 = 0x08000100;

final _foundation = DynamicLibrary.open(
  '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation',
);
final _security = DynamicLibrary.open(
  '/System/Library/Frameworks/Security.framework/Security',
);

typedef _Word1 = IntPtr Function(IntPtr);
typedef _Word2 = IntPtr Function(IntPtr, IntPtr);
typedef _Word3 = IntPtr Function(IntPtr, IntPtr, IntPtr);
typedef _Word4 = IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr);
typedef _Int1 = int Function(int);
typedef _Int2 = int Function(int, int);
typedef _Int3 = int Function(int, int, int);
typedef _Int4 = int Function(int, int, int, int);

final _allocate = _foundation.lookupFunction<_Word3, _Int3>(
  'CFAllocatorAllocate',
);
final _free = _foundation
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'CFAllocatorDeallocate',
    );
final _release = _foundation
    .lookupFunction<Void Function(IntPtr), void Function(int)>('CFRelease');
final _newData = _foundation.lookupFunction<_Word3, _Int3>('CFDataCreate');
final _newText = _foundation
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr, Uint32, Uint8),
      int Function(int, int, int, int, int)
    >('CFStringCreateWithBytes');
final _copyText = _foundation
    .lookupFunction<Uint8 Function(IntPtr, IntPtr, IntPtr, Uint32), _Int4>(
      'CFStringGetCString',
    );
final _newDate = _foundation
    .lookupFunction<IntPtr Function(IntPtr, Double), int Function(int, double)>(
      'CFDateCreate',
    );
final _newArray = _foundation.lookupFunction<_Word4, _Int4>('CFArrayCreate');
final Pointer<Void> _keeps = _foundation.lookup('kCFTypeArrayCallBacks');
final _codeOf = _foundation.lookupFunction<_Word1, _Int1>('CFErrorGetCode');
final _describe = _foundation.lookupFunction<_Word1, _Int1>(
  'CFErrorCopyDescription',
);

final _newCertificate = _security.lookupFunction<_Word2, _Int2>(
  'SecCertificateCreateWithData',
);
final _newPolicy = _security
    .lookupFunction<IntPtr Function(Uint8, IntPtr), _Int2>(
      'SecPolicyCreateSSL',
    );
final _newTrust = _security
    .lookupFunction<Int32 Function(IntPtr, IntPtr, IntPtr), _Int3>(
      'SecTrustCreateWithCertificates',
    );
final _setDate = _security
    .lookupFunction<Int32 Function(IntPtr, IntPtr), _Int2>(
      'SecTrustSetVerifyDate',
    );
final _setLoads = _security
    .lookupFunction<Int32 Function(IntPtr, Uint8), _Int2>(
      'SecTrustSetNetworkFetchAllowed',
    );
final _evaluate = _security
    .lookupFunction<Uint8 Function(IntPtr, IntPtr), _Int2>(
      'SecTrustEvaluateWithError',
    );
