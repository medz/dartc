part of 'tls.dart';

// The functions of OpenSSL 3. They come from the library when they are first
// used, so that other programs do not load it.

final _sslMethod = _ssl.lookupFunction<IntPtr Function(), int Function()>(
  'TLS_method',
);
final _contextNew = _ssl
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>('SSL_CTX_new');
final _contextFree = _ssl
    .lookupFunction<Void Function(IntPtr), void Function(int)>('SSL_CTX_free');
final _contextControl = _ssl
    .lookupFunction<
      Long Function(IntPtr, Int, Long, IntPtr),
      int Function(int, int, int, int)
    >('SSL_CTX_ctrl');
final _contextUseCertificate = _ssl
    .lookupFunction<
      Int Function(IntPtr, Int, IntPtr),
      int Function(int, int, int)
    >('SSL_CTX_use_certificate_ASN1');
final _contextUseKey = _ssl
    .lookupFunction<Int Function(IntPtr, IntPtr), int Function(int, int)>(
      'SSL_CTX_use_PrivateKey',
    );
final _contextUseSystemRoots = _ssl
    .lookupFunction<Int Function(IntPtr), int Function(int)>(
      'SSL_CTX_set_default_verify_paths',
    );
final _contextStore = _ssl
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'SSL_CTX_get_cert_store',
    );
final _contextSetChooser = _ssl
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr),
      void Function(int, int, int)
    >('SSL_CTX_set_alpn_select_cb');
final _contextSetKeyLog = _ssl
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'SSL_CTX_set_keylog_callback',
    );
final _contextSetOptions = _ssl
    .lookupFunction<IntPtr Function(IntPtr, IntPtr), int Function(int, int)>(
      'SSL_CTX_set_options',
    );
final _sslNew = _ssl.lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
  'SSL_new',
);
final _sslFree = _ssl.lookupFunction<Void Function(IntPtr), void Function(int)>(
  'SSL_free',
);
final _sslSetBuffers = _ssl
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr),
      void Function(int, int, int)
    >('SSL_set_bio');
final _sslSetServer = _ssl
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'SSL_set_accept_state',
    );
final _sslSetClient = _ssl
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'SSL_set_connect_state',
    );
final _sslControl = _ssl
    .lookupFunction<
      Long Function(IntPtr, Int, Long, IntPtr),
      int Function(int, int, int, int)
    >('SSL_ctrl');
final _sslSetAlpn = _ssl
    .lookupFunction<
      Int Function(IntPtr, IntPtr, UnsignedInt),
      int Function(int, int, int)
    >('SSL_set_alpn_protos');
final _sslAlpn = _ssl
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr),
      void Function(int, int, int)
    >('SSL_get0_alpn_selected');
final _sslSetVerify = _ssl
    .lookupFunction<
      Void Function(IntPtr, Int, IntPtr),
      void Function(int, int, int)
    >('SSL_set_verify');
final _sslParameters = _ssl
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'SSL_get0_param',
    );
final _sslSetAuthorityNames = _ssl
    .lookupFunction<Void Function(IntPtr, IntPtr), void Function(int, int)>(
      'SSL_set_client_CA_list',
    );
final _sslDoHandshake = _ssl
    .lookupFunction<Int Function(IntPtr), int Function(int)>(
      'SSL_do_handshake',
    );
final _sslReadData = _ssl
    .lookupFunction<
      Int Function(IntPtr, IntPtr, Int),
      int Function(int, int, int)
    >('SSL_read');
final _sslWriteData = _ssl
    .lookupFunction<
      Int Function(IntPtr, IntPtr, Int),
      int Function(int, int, int)
    >('SSL_write');
final _sslShutdown = _ssl
    .lookupFunction<Int Function(IntPtr), int Function(int)>('SSL_shutdown');
final _sslError = _ssl
    .lookupFunction<Int Function(IntPtr, Int), int Function(int, int)>(
      'SSL_get_error',
    );
final _sslVerifyResult = _ssl
    .lookupFunction<Long Function(IntPtr), int Function(int)>(
      'SSL_get_verify_result',
    );
final _sslPeerCertificate = _ssl
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'SSL_get1_peer_certificate',
    );

final _bufferNew = _crypto
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>('BIO_new');
final _bufferMethod = _crypto.lookupFunction<IntPtr Function(), int Function()>(
  'BIO_s_mem',
);
final _bufferWrite = _crypto
    .lookupFunction<
      Int Function(IntPtr, IntPtr, Int),
      int Function(int, int, int)
    >('BIO_write');
final _bufferSetFlags = _crypto
    .lookupFunction<Void Function(IntPtr, Int), void Function(int, int)>(
      'BIO_set_flags',
    );
final _bufferClearFlags = _crypto
    .lookupFunction<Void Function(IntPtr, Int), void Function(int, int)>(
      'BIO_clear_flags',
    );
final _methodNew = _crypto
    .lookupFunction<IntPtr Function(Int, IntPtr), int Function(int, int)>(
      'BIO_meth_new',
    );
final _bufferFree = _crypto
    .lookupFunction<Int Function(IntPtr), int Function(int)>('BIO_free');
final _errorGet = _crypto.lookupFunction<IntPtr Function(), int Function()>(
  'ERR_get_error',
);
final _errorPeek = _crypto.lookupFunction<IntPtr Function(), int Function()>(
  'ERR_peek_error',
);
final _errorClear = _crypto.lookupFunction<Void Function(), void Function()>(
  'ERR_clear_error',
);
final _errorDescribe = _crypto
    .lookupFunction<
      Void Function(IntPtr, IntPtr, IntPtr),
      void Function(int, int, int)
    >('ERR_error_string_n');
final _verifyDescribe = _crypto
    .lookupFunction<IntPtr Function(Long), int Function(int)>(
      'X509_verify_cert_error_string',
    );
final _x509Read = _crypto
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Long),
      int Function(int, int, int)
    >('d2i_X509');
final _x509Write = _crypto
    .lookupFunction<Int Function(IntPtr, IntPtr), int Function(int, int)>(
      'i2d_X509',
    );
final _x509Free = _crypto
    .lookupFunction<Void Function(IntPtr), void Function(int)>('X509_free');
final _x509Subject = _crypto
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'X509_get_subject_name',
    );
final _nameCopy = _crypto
    .lookupFunction<IntPtr Function(IntPtr), int Function(int)>(
      'X509_NAME_dup',
    );
final _storeAdd = _crypto
    .lookupFunction<Int Function(IntPtr, IntPtr), int Function(int, int)>(
      'X509_STORE_add_cert',
    );
final _parametersSetHost = _crypto
    .lookupFunction<
      Int Function(IntPtr, IntPtr, IntPtr),
      int Function(int, int, int)
    >('X509_VERIFY_PARAM_set1_host');
final _parametersSetAddress = _crypto
    .lookupFunction<Int Function(IntPtr, IntPtr), int Function(int, int)>(
      'X509_VERIFY_PARAM_set1_ip_asc',
    );
final _stackNew = _crypto.lookupFunction<IntPtr Function(), int Function()>(
  'OPENSSL_sk_new_null',
);
final _stackPush = _crypto
    .lookupFunction<Int Function(IntPtr, IntPtr), int Function(int, int)>(
      'OPENSSL_sk_push',
    );
final _stackCount = _crypto
    .lookupFunction<Int Function(IntPtr), int Function(int)>('OPENSSL_sk_num');
final _stackValue = _crypto
    .lookupFunction<IntPtr Function(IntPtr, Int), int Function(int, int)>(
      'OPENSSL_sk_value',
    );
final _stackFree = _crypto
    .lookupFunction<Void Function(IntPtr), void Function(int)>(
      'OPENSSL_sk_free',
    );
final _keyRead = _crypto
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Long),
      int Function(int, int, int)
    >('d2i_AutoPrivateKey');
final _keyWrite = _crypto
    .lookupFunction<Int Function(IntPtr, IntPtr), int Function(int, int)>(
      'i2d_PrivateKey',
    );
final _keyFree = _crypto
    .lookupFunction<Void Function(IntPtr), void Function(int)>('EVP_PKEY_free');
final _keyReadPem = _crypto
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int)
    >('PEM_read_bio_PrivateKey');
final _bundleRead = _crypto
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Long),
      int Function(int, int, int)
    >('d2i_PKCS12');
final _bundleParse = _crypto
    .lookupFunction<
      Int Function(IntPtr, IntPtr, IntPtr, IntPtr, IntPtr),
      int Function(int, int, int, int, int)
    >('PKCS12_parse');
final _bundleFree = _crypto
    .lookupFunction<Void Function(IntPtr), void Function(int)>('PKCS12_free');
