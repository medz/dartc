part of 'tls.dart';

// The functions of Secure Transport and what belongs to it. They come from the
// library when they are first used, so that other programs do not load it.

final _security = DynamicLibrary.open(
  '/System/Library/Frameworks/Security.framework/Security',
);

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
final _securityText = _security
    .lookupFunction<IntPtr Function(Int32, IntPtr), int Function(int, int)>(
      'SecCopyErrorMessageString',
    );
final _certificateCreate = _security
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'SecCertificateCreateWithData',
    );
final _certificateData = _security
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'SecCertificateCopyData',
    );
final _policyCreate = _security
    .lookupFunction<IntPtr Function(Uint8, IntPtr), int Function(int, int)>(
      'SecPolicyCreateSSL',
    );
final _trustSetPolicies = _security
    .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
      'SecTrustSetPolicies',
    );
final _trustSetAnchors = _security
    .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
      'SecTrustSetAnchorCertificates',
    );
final _trustSetOnlyAnchors = _security
    .lookupFunction<Int32 Function(IntPtr, Uint8), int Function(int, int)>(
      'SecTrustSetAnchorCertificatesOnly',
    );
final _trustSetNetwork = _security
    .lookupFunction<Int32 Function(IntPtr, Uint8), int Function(int, int)>(
      'SecTrustSetNetworkFetchAllowed',
    );
final _trustEvaluate = _security
    .lookupFunction<Uint8 Function(IntPtr, IntPtr), int Function(int, int)>(
      'SecTrustEvaluateWithError',
    );
final _trustChain = _security
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'SecTrustCopyCertificateChain',
    );
final _keyCreate = _security
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('SecKeyCreateWithData');
final _keyData = _security
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'SecKeyCopyExternalRepresentation',
    );
final _identityCreate = _security
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('SecIdentityCreate');
final _identityKey = _security
    .lookupFunction<Int32 Function(IntPtr, IntPtr), int Function(int, int)>(
      'SecIdentityCopyPrivateKey',
    );
final _bundleImport = _security
    .lookupFunction<
      Int32 Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('SecPKCS12Import');
final _itemImport = _security
    .lookupFunction<
      Int32 Function(
        IntPtr,
        IntPtr,
        IntPtr,
        IntPtr,
        Uint32,
        IntPtr,
        IntPtr,
        IntPtr,
      ),
      int Function(int, int, int, int, int, int, int, int)
    >('SecItemImport');
