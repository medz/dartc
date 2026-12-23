part of 'tls.dart';

// Functions of the Windows API for secure connections, as their reference pages
// declare them. A handle of SSPI is two words, so those take its address.

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, Uint32)>(
  symbol: 'BCryptOpenAlgorithmProvider',
  isLeaf: true,
)
external int _openAlgorithm(
  int handle,
  int name,
  int implementation,
  int flags,
);

@Native<Int32 Function(IntPtr, Uint32)>(
  symbol: 'BCryptCloseAlgorithmProvider',
  isLeaf: true,
)
external int _closeAlgorithm(int algorithm, int flags);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, Uint32, Uint32)>(
  symbol: 'BCryptSetProperty',
  isLeaf: true,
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
  isLeaf: true,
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

@Native<Int32 Function(IntPtr)>(symbol: 'BCryptDestroyKey', isLeaf: true)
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
>(symbol: 'BCryptDecrypt', isLeaf: true)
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
>(symbol: 'BCryptDeriveKeyPBKDF2', isLeaf: true)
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
  isLeaf: true,
)
external int _openKeyStorage(int handle, int name, int flags);

@Native<
  Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, Uint32, Uint32)
>(symbol: 'NCryptImportKey', isLeaf: true)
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

@Native<Int32 Function(IntPtr, Uint32)>(symbol: 'NCryptDeleteKey', isLeaf: true)
external int _deleteKey(int key, int flags);

@Native<Int32 Function(IntPtr)>(symbol: 'NCryptFreeObject', isLeaf: true)
external int _freeKeyObject(int object);

@Native<IntPtr Function(IntPtr, Uint32, IntPtr, Uint32, IntPtr)>(
  symbol: 'CertOpenStore',
  isLeaf: true,
)
external int _openStore(
  int provider,
  int encoding,
  int cryptography,
  int flags,
  int parameter,
);

@Native<Int32 Function(IntPtr, Uint32)>(symbol: 'CertCloseStore', isLeaf: true)
external int _closeStore(int store, int flags);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, Uint32, Uint32, IntPtr)>(
  symbol: 'CertAddEncodedCertificateToStore',
  isLeaf: true,
)
external int _addToStore(
  int store,
  int encoding,
  int data,
  int size,
  int disposition,
  int context,
);

@Native<Int32 Function(IntPtr)>(
  symbol: 'CertFreeCertificateContext',
  isLeaf: true,
)
external int _freeCertificate(int certificate);

@Native<Int32 Function(IntPtr, Uint32, Uint32, IntPtr)>(
  symbol: 'CertSetCertificateContextProperty',
  isLeaf: true,
)
external int _setCertificateProperty(
  int certificate,
  int property,
  int flags,
  int value,
);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: 'CryptAcquireCertificatePrivateKey',
  isLeaf: true,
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
  isLeaf: true,
)
external int _createEngine(int configuration, int engine);

@Native<Void Function(IntPtr)>(
  symbol: 'CertFreeCertificateChainEngine',
  isLeaf: true,
)
external void _freeEngine(int engine);

@Native<
  Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr, Uint32, IntPtr, IntPtr)
>(symbol: 'CertGetCertificateChain', isLeaf: true)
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

@Native<Void Function(IntPtr)>(symbol: 'CertFreeCertificateChain', isLeaf: true)
external void _freeChain(int chain);

@Native<Int32 Function(IntPtr, IntPtr, IntPtr, IntPtr)>(
  symbol: 'CertVerifyCertificateChainPolicy',
  isLeaf: true,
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
>(symbol: 'AcquireCredentialsHandleW', isLeaf: true)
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

@Native<Int32 Function(IntPtr)>(symbol: 'FreeCredentialsHandle', isLeaf: true)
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
>(symbol: 'InitializeSecurityContextW', isLeaf: true)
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
>(symbol: 'AcceptSecurityContext', isLeaf: true)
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

@Native<Int32 Function(IntPtr)>(symbol: 'DeleteSecurityContext', isLeaf: true)
external int _deleteContext(int context);

@Native<Int32 Function(IntPtr, Uint32, IntPtr)>(
  symbol: 'QueryContextAttributesW',
  isLeaf: true,
)
external int _askContext(int context, int attribute, int result);

@Native<Int32 Function(IntPtr, IntPtr)>(
  symbol: 'ApplyControlToken',
  isLeaf: true,
)
external int _controlContext(int context, int input);

@Native<Int32 Function(IntPtr, Uint32, IntPtr, Uint32)>(
  symbol: 'EncryptMessage',
  isLeaf: true,
)
external int _encryptMessage(int context, int quality, int message, int number);

@Native<Int32 Function(IntPtr, IntPtr, Uint32, IntPtr)>(
  symbol: 'DecryptMessage',
  isLeaf: true,
)
external int _decryptMessage(int context, int message, int number, int quality);

@Native<Int32 Function(IntPtr)>(symbol: 'FreeContextBuffer', isLeaf: true)
external int _freeBuffer(int buffer);
