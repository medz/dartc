import 'package:dartc_libraries/io/io.dart';

/// What the documentation comments of dart:io and the documents that they name
/// say about its constants.
void main() {
  headers();
  codes();
  signals();
}

/// RFC 2616, sections 4.5, 5.3, 6.2 and 7.1.
void headers() {
  const general =
      'cache-control connection date pragma trailer transfer-encoding upgrade '
      'via warning';
  const entity =
      'allow content-encoding content-language content-length '
      'content-location content-md5 content-range content-type expires '
      'last-modified';
  const request =
      'accept accept-charset accept-encoding accept-language authorization '
      'expect from host if-match if-modified-since if-none-match if-range '
      'if-unmodified-since max-forwards proxy-authorization range referer te '
      'user-agent';
  const response =
      'accept-ranges age etag location proxy-authenticate retry-after server '
      'vary www-authenticate content-disposition';
  assert(HttpHeaders.generalHeaders.join(' ') == general);
  assert(HttpHeaders.entityHeaders.join(' ') == entity);
  assert(HttpHeaders.requestHeaders.join(' ') == request);
  assert(HttpHeaders.responseHeaders.join(' ') == response);
  assert(HttpHeaders.cookieHeader == 'cookie');
  assert(HttpHeaders.setCookieHeader == 'set-cookie');
  // Those of the Fetch standard.
  const prefix = 'access-control-';
  assert(
    HttpHeaders.accessControlAllowCredentialsHeader ==
        '${prefix}allow-credentials',
  );
  assert(
    HttpHeaders.accessControlAllowHeadersHeader == '${prefix}allow-headers',
  );
  assert(
    HttpHeaders.accessControlAllowMethodsHeader == '${prefix}allow-methods',
  );
  assert(HttpHeaders.accessControlAllowOriginHeader == '${prefix}allow-origin');
  assert(
    HttpHeaders.accessControlExposeHeadersHeader == '${prefix}expose-headers',
  );
  assert(HttpHeaders.accessControlMaxAgeHeader == '${prefix}max-age');
  assert(
    HttpHeaders.accessControlRequestHeadersHeader == '${prefix}request-headers',
  );
  assert(
    HttpHeaders.accessControlRequestMethodHeader == '${prefix}request-method',
  );
}

void codes() {
  assert(
    HttpClient.defaultHttpPort == 80 && HttpClient.defaultHttpsPort == 443,
  );
  // RFC 6455, section 7.4.1.
  assert(WebSocketStatus.protocolError == 1002);
  assert(WebSocketStatus.unsupportedData == 1003);
  assert(WebSocketStatus.reserved1004 == 1004);
  assert(WebSocketStatus.invalidFramePayloadData == 1007);
  assert(WebSocketStatus.policyViolation == 1008);
  assert(WebSocketStatus.messageTooBig == 1009);
  assert(WebSocketStatus.missingMandatoryExtension == 1010);
  assert(WebSocketStatus.internalServerError == 1011);
  assert(WebSocketStatus.reserved1015 == 1015);
  assert(ZLibOption.minWindowBits == 8 && ZLibOption.maxWindowBits == 15);
  assert(ZLibOption.minLevel == -1 && ZLibOption.maxLevel == 9);
  assert(ZLibOption.minMemLevel == 1 && ZLibOption.maxMemLevel == 9);
  assert(ZLibOption.strategyFixed == 4);
  assert(
    <StdioType>[.terminal, .pipe, .file, .other].map((e) => e.name).join(' ') ==
        'terminal pipe file other',
  );
  // The numbers of the protocols, which IANA assigns.
  assert(RawSocketOption.levelIPv6 == 41 && RawSocketOption.levelUdp == 17);
}

/// The names with their numbers, which POSIX fixes for some.
void signals() {
  const all = <ProcessSignal>[
    .sigquit, .sigill, .sigtrap, .sigabrt, .sigbus, .sigfpe, //
    .sigsegv, .sigpipe, .sigalrm, .sigchld, .sigcont, .sigstop, .sigtstp, //
    .sigttin, .sigttou, .sigurg, .sigxcpu, .sigxfsz, .sigvtalrm, .sigprof, //
    .sigpoll, .sigsys,
  ];
  assert(
    all.join(' ') ==
        'SIGQUIT SIGILL SIGTRAP SIGABRT SIGBUS SIGFPE SIGSEGV SIGPIPE SIGALRM '
            'SIGCHLD SIGCONT SIGSTOP SIGTSTP SIGTTIN SIGTTOU SIGURG SIGXCPU '
            'SIGXFSZ SIGVTALRM SIGPROF SIGPOLL SIGSYS',
  );
  assert(ProcessSignal.sigquit.signalNumber == 3);
  assert(ProcessSignal.sigabrt.signalNumber == 6);
  assert(ProcessSignal.sigalrm.signalNumber == 14);
}
