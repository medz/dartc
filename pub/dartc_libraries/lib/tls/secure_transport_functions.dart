part of 'tls.dart';

// The functions of Secure Transport.

final _sslCreate = _security
    .lookupFunction<
      IntPtr Function(IntPtr, Int, Int),
      int Function(int, int, int)
    >('SSLCreateContext');
final _sslSetFunctions = _security
    .lookupFunction<
      Int32 Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('SSLSetIOFuncs');
final _sslSetOption = _security
    .lookupFunction<
      Int32 Function(IntPtr, Int, Uint8),
      int Function(int, int, int)
    >('SSLSetSessionOption');
final _sslSetLeastVersion = _security
    .lookupFunction<Int32 Function(IntPtr, Int), int Function(int, int)>(
      'SSLSetProtocolVersionMin',
    );
final _sslSetHost = _security
    .lookupFunction<
      Int32 Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('SSLSetPeerDomainName');
final _sslSetCertificate = _security
    .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
      'SSLSetCertificate',
    );
final _sslSetClientSide = _security
    .lookupFunction<Int32 Function(IntPtr, Int), int Function(int, int)>(
      'SSLSetClientSideAuthenticate',
    );
final _sslSetAuthorities = _security
    .lookupFunction<
      Int32 Function(IntPtr, IntPtr, Uint8),
      int Function(int, int, int)
    >('SSLSetCertificateAuthorities');
final _sslSetProtocols = _security
    .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
      'SSLSetALPNProtocols',
    );
final _sslProtocols = _security
    .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
      'SSLCopyALPNProtocols',
    );
final _sslTrust = _security
    .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
      'SSLCopyPeerTrust',
    );
final _sslShakeHands = _security
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('SSLHandshake');
final _sslRead = _security
    .lookupFunction<
      Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int)
    >('SSLRead');
final _sslWrite = _security
    .lookupFunction<
      Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int)
    >('SSLWrite');
final _sslClose = _security
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('SSLClose');
