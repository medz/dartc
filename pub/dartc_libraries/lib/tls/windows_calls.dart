part of 'tls.dart';

// Functions of the Windows API for secure connections, as their reference pages
// declare them. A handle of SSPI is two words, so those take its address.

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, Uint32)>(
  symbol: 'BCryptOpenAlgorithmProvider',
)
external int _openAlgorithm(
  int handle,
  int name,
  int implementation,
  int flags,
);

@Native<Int32 Function(IntPtr, Uint32)>(symbol: 'BCryptCloseAlgorithmProvider')
external int _closeAlgorithm(int algorithm, int flags);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'BCryptSetProperty',
)
external int _setCipherProperty(
  int object,
  int name,
  int value,
  int size,
  int flags,
);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, Uint32, IntPtr, Uint32, Uint32)>(
  symbol: 'BCryptGenerateSymmetricKey',
)
external int _makeCipherKey(
  int algorithm,
  int handle,
  int object,
  int objectSize,
  int secret,
  int size,
  int flags,
);

@Native<Int32 Function(IntPtr)>(symbol: 'BCryptDestroyKey')
external int _destroyCipherKey(int key);

@Native<
  Int32 Function(
    IntPtr,
    IntPtr,
    Uint32,
    IntPtr,
    IntPtr,
    Uint32,
    IntPtr,
    Uint32,
    IntPtr,
    Uint32,
  )
>(symbol: 'BCryptDecrypt')
external int _decryptBlocks(
  int key,
  int data,
  int size,
  int padding,
  int block,
  int blockSize,
  int result,
  int room,
  int length,
  int flags,
);

@Native<
  Int32 Function(
    IntPtr,
    IntPtr,
    Uint32,
    IntPtr,
    Uint32,
    Uint64,
    IntPtr,
    Uint32,
    Uint32,
  )
>(symbol: 'BCryptDeriveKeyPBKDF2')
external int _deriveFromPassword(
  int digest,
  int password,
  int length,
  int salt,
  int saltLength,
  int rounds,
  int key,
  int size,
  int flags,
);

@Native<Int32 Function(IntPtr, IntPtr, Uint32)>(
  symbol: 'NCryptOpenStorageProvider',
)
external int _openKeyStorage(int handle, int name, int flags);

@Native<
  Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, Uint32, Uint32)
>(symbol: 'NCryptImportKey')
external int _importKey(
  int storage,
  int wrapping,
  int kind,
  int parameters,
  int handle,
  int data,
  int size,
  int flags,
);

@Native<Int32 Function(IntPtr, Uint32)>(symbol: 'NCryptDeleteKey')
external int _deleteKey(int key, int flags);

@Native<Int32 Function(IntPtr)>(symbol: 'NCryptFreeObject')
external int _freeKeyObject(int object);

@Native<IntPtr Function(IntPtr, Uint32, IntPtr, Uint32, IntPtr)>(
  symbol: 'CertOpenStore',
)
external int _openStore(
  int provider,
  int encoding,
  int cryptography,
  int flags,
  int parameter,
);

@Native<Int32 Function(IntPtr, Uint32)>(symbol: 'CertCloseStore')
external int _closeStore(int store, int flags);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, Uint32, Uint32, IntPtr)>(
  symbol: 'CertAddEncodedCertificateToStore',
)
external int _addToStore(
  int store,
  int encoding,
  int data,
  int size,
  int disposition,
  int context,
);

@Native<Int32 Function(IntPtr)>(symbol: 'CertFreeCertificateContext')
external int _freeCertificate(int certificate);

@Native<Int32 Function(IntPtr, Uint32, Uint32, IntPtr)>(
  symbol: 'CertSetCertificateContextProperty',
)
external int _setCertificateProperty(
  int certificate,
  int property,
  int flags,
  int value,
);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: 'CryptAcquireCertificatePrivateKey',
)
external int _findPrivateKey(
  int certificate,
  int flags,
  int parameters,
  int key,
  int kind,
  int isOurs,
);

@Native<Int32 Function(IntPtr, IntPtr)>(
  symbol: 'CertCreateCertificateChainEngine',
)
external int _createEngine(int configuration, int engine);

@Native<Void Function(IntPtr)>(symbol: 'CertFreeCertificateChainEngine')
external void _freeEngine(int engine);

@Native<
  Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, Uint32, IntPtr, IntPtr)
>(symbol: 'CertGetCertificateChain')
external int _buildChain(
  int engine,
  int certificate,
  int time,
  int store,
  int parameters,
  int flags,
  int reserved,
  int chain,
);

@Native<Void Function(IntPtr)>(symbol: 'CertFreeCertificateChain')
external void _freeChain(int chain);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: 'CertVerifyCertificateChainPolicy',
)
external int _checkChain(int policy, int chain, int parameters, int status);

@Native<
  Int32 Function(
    IntPtr,
    IntPtr,
    Uint32,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
  )
>(symbol: 'AcquireCredentialsHandleW')
external int _acquireCredential(
  int principal,
  int package,
  int use,
  int logon,
  int data,
  int keyFunction,
  int keyArgument,
  int credential,
  int expiry,
);

@Native<Int32 Function(IntPtr)>(symbol: 'FreeCredentialsHandle')
external int _freeCredential(int credential);

@Native<
  Int32 Function(
    IntPtr,
    IntPtr,
    IntPtr,
    Uint32,
    Uint32,
    Uint32,
    IntPtr,
    Uint32,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
  )
>(symbol: 'InitializeSecurityContextW')
external int _connectContext(
  int credential,
  int context,
  int host,
  int flags,
  int reserved,
  int order,
  int input,
  int more,
  int result,
  int output,
  int attributes,
  int expiry,
);

@Native<
  Int32 Function(
    IntPtr,
    IntPtr,
    IntPtr,
    Uint32,
    Uint32,
    IntPtr,
    IntPtr,
    IntPtr,
    IntPtr,
  )
>(symbol: 'AcceptSecurityContext')
external int _acceptContext(
  int credential,
  int context,
  int input,
  int flags,
  int order,
  int result,
  int output,
  int attributes,
  int expiry,
);

@Native<Int32 Function(IntPtr)>(symbol: 'DeleteSecurityContext')
external int _deleteContext(int context);

@Native<Int32 Function(IntPtr, Uint32, IntPtr)>(
  symbol: 'QueryContextAttributesW',
)
external int _askContext(int context, int attribute, int result);

@Native<Int32 Function(IntPtr, IntPtr)>(symbol: 'ApplyControlToken')
external int _controlContext(int context, int input);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, Uint32)>(
  symbol: 'EncryptMessage',
)
external int _encryptMessage(int context, int quality, int message, int number);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr)>(
  symbol: 'DecryptMessage',
)
external int _decryptMessage(int context, int message, int number, int quality);

@Native<Int32 Function(IntPtr)>(symbol: 'FreeContextBuffer')
external int _freeBuffer(int buffer);
