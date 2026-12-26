# TLS of one process

A server and its clients are in one program and use the loopback address.
[A client](https://github.com/dart-lang/sdk/blob/fa8c1270c374c1346931583a17c3b7f278d3822d/sdk/lib/io/secure_socket.dart) connects, checks the certificate
and both ends close in order (`connect`). One pair sends 16 bytes to and fro
(`message`), or 64 KiB at a time in one direction until the server has all of them
(`stream`). Both ends offer one protocol.

Each connection adds one, each message the 16 bytes that come back, and the
stream its length.

Both ends of dartc are `pub/tls`, with version 1.3. The C uses the libraries of
the system. On macOS its client is one of Network.framework and its server one of
Secure Transport, which has only version 1.2 of TLS. On Linux both of its ends are
OpenSSL with version 1.3, on the files themselves.

The certificate is one of `127.0.0.1`, signed by itself, and starts before
Apple's limit of 825 days came to hold.

## Native measurements

macOS was measured with the change to `pub/tls`, on an Apple M3 Max: the cycles of
the processor, the median of 7 runs, and the C of Apple clang 21 with `-O3`.

| Input | macOS: dartc | C | dartc / C |
| --- | ---: | ---: | ---: |
| `connect 200` | 620 M | 957 M | 0.65 |
| `message 20000` | 815 M | 2284 M | 0.36 |
| `stream 4000` | 864 M | 688 M | 1.26 |

Linux was measured with the change to `pub/tls`, on an Intel Xeon with 2.3 GHz:
the processor time, the median of 15 runs, OpenSSL 3.0.13 and the C of GCC 13 with
`-O3`.

| Input | Linux x64: dartc | C | dartc / C |
| --- | ---: | ---: | ---: |
| `connect 400` | 422 ms | 270 ms | 1.56 |
| `message 20000` | 124 ms | 108 ms | 1.15 |
| `stream 4000` | 357 ms | 148 ms | 2.41 |

The bytes are those of dartc and C. dartc brings its runtime and libraries and the
cryptography too, for which the C on Linux loads 6 MB of OpenSSL. The peak of
memory on macOS is 2.5 / 3.9 MB for `message` and 3.8 / 3.9 MB for `stream`. On
Linux it is 1.7 / 7.6 MB and 2.9 / 7.7 MB.

| | macOS ARM64 | Linux x64 |
| --- | ---: | ---: |
| File | 558,969 / 41,400 | 550,040 / 88,208 |

### What is left

Both ends of dartc exchange keys with X25519 and ML-KEM-768 together, which takes
0.37 ms for each connection on Linux. OpenSSL 3.0 only has X25519. Without
ML-KEM-768, `connect` takes 1.03 times as long as the C there.

On Linux each side of a stream takes 0.68 ns for each byte, nearly all of it in
AES-128-GCM. OpenSSL works on many blocks at once, with instructions for vectors.
dartc finds the instructions for one block at a time in plain Dart. A short
message costs more too, since each of its records takes a few small lists.

On macOS the framers of Network.framework run on a thread of the system, and the
C wakes it for each record. `pub/tls` needs no other thread, so a message takes
about a third of the cycles. In a stream the C encrypts on one thread and decrypts
on another, and ends in half the time.

## Program and expected output

```dart program.dart
// Arguments: connect 200
// Arguments: message 20000
// Arguments: stream 4000

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const certificate = '''
-----BEGIN CERTIFICATE-----
MIIBZTCCAQugAwIBAgIUAcIMxjLGB8Y7Qqsl3UhaMf0mK9wwCgYIKoZIzj0EAwIw
FDESMBAGA1UEAwwJbG9jYWxob3N0MCAXDTE5MDEwMTAwMDAwMFoYDzIwOTkwMTAx
MDAwMDAwWjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwWTATBgcqhkjOPQIBBggqhkjO
PQMBBwNCAARslJUhx2MOjMvygjinVtKddUA9/cwNmRh3NTV92se16YaD1QiJQlRh
sQqRx2UgU+0OjcQO1+6epHcjIKaQcEF6ozkwNzAPBgNVHRMBAf8EBTADAQH/MA8G
A1UdEQQIMAaHBH8AAAEwEwYDVR0lBAwwCgYIKwYBBQUHAwEwCgYIKoZIzj0EAwID
SAAwRQIgVPXJpFHUAPpWE5rLuDTAEJiu+8B1GYS1vVqWeeeJPigCIQCx93TyzWOz
PIir+QikOhGA3s2s+xXhfHOLJlwiFoxXZg==
-----END CERTIFICATE-----
''';
const key = '''
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgbWhUGmqwjUfBdXIE
Z3PGeWBQbXtwGr9v+wpacVo95quhRANCAARslJUhx2MOjMvygjinVtKddUA9/cwN
mRh3NTV92se16YaD1QiJQlRhsQqRx2UgU+0OjcQO1+6epHcjIKaQcEF6
-----END PRIVATE KEY-----
''';

final context = SecurityContext()
  ..setTrustedCertificatesBytes(ascii.encode(certificate));

Future<SecureSocket> open(SecureServerSocket server) => SecureSocket.connect(
  server.address,
  server.port,
  context: context,
  supportedProtocols: ['a'],
);

Future<int> connect(SecureServerSocket server, int n) async {
  var total = 0;
  server.listen((peer) async {
    await peer.drain<void>();
    await peer.close();
  });
  for (var i = 0; i < n; i++) {
    final client = await open(server);
    await client.close();
    await client.drain<void>();
    total++;
  }
  return total;
}

Future<int> message(SecureServerSocket server, int n) async {
  server.listen((peer) => peer.listen(peer.add, onDone: peer.close));
  final client = await open(server);
  final bytes = Uint8List(16);
  var left = n, missing = 16, total = 0;
  client.add(bytes);
  await for (final part in client) {
    total += part.length;
    missing -= part.length;
    if (missing > 0) continue;
    missing = 16;
    if (--left == 0) {
      await client.close();
    } else {
      client.add(bytes);
    }
  }
  return total;
}

Future<int> stream(SecureServerSocket server, int n) async {
  final accepted = server.first;
  final client = await open(server);
  final peer = await accepted;
  Future<void> send() async {
    final bytes = Uint8List(1 << 16);
    for (var i = 0; i < n; i++) {
      client.add(bytes);
      await client.flush();
    }
    await client.close();
  }

  final sent = send();
  var total = 0;
  await for (final part in peer) {
    total += part.length;
  }
  await sent;
  await peer.close();
  await client.drain<void>();
  return total;
}

Future<void> main(List<String> args) async {
  final n = int.parse(args[1]);
  final server = await SecureServerSocket.bind(
    InternetAddress.loopbackIPv4,
    0,
    SecurityContext()
      ..useCertificateChainBytes(ascii.encode(certificate))
      ..usePrivateKeyBytes(ascii.encode(key)),
    supportedProtocols: ['a'],
  );
  final total = await switch (args[0]) {
    'connect' => connect(server, n),
    'message' => message(server, n),
    _ => stream(server, n),
  };
  await server.close();
  print(total);
}
```

```text stdout.connect
200
```

```text stdout.message
320000
```

```text stdout.stream
262144000
```

## Common native caller

```c caller.c
// Links on macos: -framework Network -framework Security -framework CoreFoundation
// Links on linux: -lssl -lcrypto
#include "caller.h"
extern int64_t run(int64_t, char);
int main(int argc, char **argv) {
  printf("%lld\n", (long long)run(input(argv[2]), argv[1][0]));
  return 0;
}
```

## C

```c kernel.c
#include "control.h"
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/tcp.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
static void check(bool holds) {
  if (!holds) outside();
}
static const char certificate_text[] =
    "-----BEGIN CERTIFICATE-----\n"
    "MIIBZTCCAQugAwIBAgIUAcIMxjLGB8Y7Qqsl3UhaMf0mK9wwCgYIKoZIzj0EAwIw\n"
    "FDESMBAGA1UEAwwJbG9jYWxob3N0MCAXDTE5MDEwMTAwMDAwMFoYDzIwOTkwMTAx\n"
    "MDAwMDAwWjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwWTATBgcqhkjOPQIBBggqhkjO\n"
    "PQMBBwNCAARslJUhx2MOjMvygjinVtKddUA9/cwNmRh3NTV92se16YaD1QiJQlRh\n"
    "sQqRx2UgU+0OjcQO1+6epHcjIKaQcEF6ozkwNzAPBgNVHRMBAf8EBTADAQH/MA8G\n"
    "A1UdEQQIMAaHBH8AAAEwEwYDVR0lBAwwCgYIKwYBBQUHAwEwCgYIKoZIzj0EAwID\n"
    "SAAwRQIgVPXJpFHUAPpWE5rLuDTAEJiu+8B1GYS1vVqWeeeJPigCIQCx93TyzWOz\n"
    "PIir+QikOhGA3s2s+xXhfHOLJlwiFoxXZg==\n"
    "-----END CERTIFICATE-----\n";
static const char key_text[] =
    "-----BEGIN PRIVATE KEY-----\n"
    "MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgbWhUGmqwjUfBdXIE\n"
    "Z3PGeWBQbXtwGr9v+wpacVo95quhRANCAARslJUhx2MOjMvygjinVtKddUA9/cwN\n"
    "mRh3NTV92se16YaD1QiJQlRhsQqRx2UgU+0OjcQO1+6epHcjIKaQcEF6\n"
    "-----END PRIVATE KEY-----\n";
static char kind;
static int64_t left, back, total;
static struct sockaddr_in address;
static char buffer[1 << 16];
static int listening(void) {
  socklen_t size = sizeof address;
  int file = socket(AF_INET, SOCK_STREAM, 0);
  address.sin_family = AF_INET;
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  check(bind(file, (struct sockaddr *)&address, sizeof address) == 0 &&
        listen(file, 128) == 0 && fcntl(file, F_SETFL, O_NONBLOCK) == 0 &&
        getsockname(file, (struct sockaddr *)&address, &size) == 0);
  return file;
}
static int accepted(int server) {
  int on = 1, file = accept(server, NULL, NULL);
  check(file >= 0 && fcntl(file, F_SETFL, O_NONBLOCK) == 0);
  setsockopt(file, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
  return file;
}
#ifdef __APPLE__
/* The client is one of Network.framework and the server one of Secure
   Transport, which has only version 1.2. One queue runs both. */
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#include <Network/Network.h>
#include <Security/SecIdentity.h>
#include <Security/SecureTransport.h>
#include <Security/Security.h>
#include <poll.h>
static CFArrayRef anchors, own;
static dispatch_queue_t queue;
static nw_parameters_t parameters;
static nw_endpoint_t endpoint;
static nw_connection_t client;
static dispatch_data_t part;

static CFDataRef decoded(const char *text) {
  const char *start = strchr(text, '\n') + 1;
  CFDataRef lines = CFDataCreate(NULL, (const UInt8 *)start,
                                 strstr(start, "-----END") - start);
  SecTransformRef decoder =
      SecDecodeTransformCreate(kSecBase64Encoding, NULL);
  SecTransformSetAttribute(decoder, kSecTransformInputAttributeName, lines,
                           NULL);
  CFDataRef result = SecTransformExecute(decoder, NULL);
  CFRelease(decoder);
  CFRelease(lines);
  check(result != NULL);
  return result;
}
static CFArrayRef one(const void *object) {
  return CFArrayCreate(NULL, &object, 1, &kCFTypeArrayCallBacks);
}
/* The words of the key that Security wants: the point, then the secret. */
static void identify(void) {
  CFDataRef text = decoded(certificate_text), wrapped = decoded(key_text);
  const UInt8 *bytes = CFDataGetBytePtr(wrapped);
  CFIndex length = CFDataGetLength(wrapped);
  UInt8 words[97];
  memcpy(words, bytes + length - 65, 65);
  memcpy(words + 65, bytes + 36, 32);
  CFDataRef data = CFDataCreate(NULL, words, sizeof words);
  const void *names[] = {kSecAttrKeyClass, kSecAttrKeyType};
  const void *values[] = {kSecAttrKeyClassPrivate,
                          kSecAttrKeyTypeECSECPrimeRandom};
  CFDictionaryRef attributes =
      CFDictionaryCreate(NULL, names, values, 2, &kCFTypeDictionaryKeyCallBacks,
                         &kCFTypeDictionaryValueCallBacks);
  SecKeyRef key = SecKeyCreateWithData(data, attributes, NULL);
  SecCertificateRef certificate = SecCertificateCreateWithData(NULL, text);
  check(key && certificate);
  anchors = one(certificate);
  own = one(SecIdentityCreate(NULL, certificate, key));
}
static bool trusts(sec_trust_t object) {
  SecTrustRef trust = sec_trust_copy_ref(object);
  SecPolicyRef policy = SecPolicyCreateSSL(true, CFSTR("127.0.0.1"));
  SecTrustSetPolicies(trust, policy);
  SecTrustSetNetworkFetchAllowed(trust, false);
  SecTrustSetAnchorCertificates(trust, anchors);
  SecTrustSetAnchorCertificatesOnly(trust, true);
  bool result = SecTrustEvaluateWithError(trust, NULL);
  CFRelease(policy);
  CFRelease(trust);
  return result;
}

typedef struct Peer {
  SSLContextRef context;
  dispatch_source_t source;
  int file;
  bool connected;
} Peer;
static OSStatus give(SSLConnectionRef at, void *data, size_t *size) {
  size_t wanted = *size;
  ssize_t count = read(((const Peer *)at)->file, data, wanted);
  *size = count > 0 ? count : 0;
  if (count == 0) return errSSLClosedNoNotify;
  if (count < 0) check(errno == EAGAIN);
  return *size == wanted ? noErr : errSSLWouldBlock;
}
static OSStatus put(SSLConnectionRef at, const void *data, size_t *size) {
  int file = ((const Peer *)at)->file;
  for (size_t done = 0; done < *size;) {
    ssize_t count = write(file, (const char *)data + done, *size - done);
    if (count < 0) {
      struct pollfd room = {file, POLLOUT, 0};
      check(errno == EAGAIN && poll(&room, 1, -1) == 1);
    } else {
      done += count;
    }
  }
  return noErr;
}
static void begin(void);
static void leave(Peer *peer) {
  SSLClose(peer->context);
  shutdown(peer->file, SHUT_WR);
  dispatch_source_cancel(peer->source);
}
static void serve(Peer *peer) {
  if (!peer->connected) {
    OSStatus status = SSLHandshake(peer->context);
    if (status == errSSLWouldBlock) return;
    check(status == noErr);
    peer->connected = true;
  }
  for (;;) {
    size_t length = 0, sent;
    OSStatus status =
        SSLRead(peer->context, buffer, sizeof buffer, &length);
    if (kind == 's') total += length;
    if (kind == 'm' && length > 0)
      check(SSLWrite(peer->context, buffer, length, &sent) == noErr);
    if (status == errSSLWouldBlock) return;
    if (status != noErr) {
      check(status == errSSLClosedGraceful || status == errSSLClosedNoNotify);
      return leave(peer);
    }
  }
}
static void welcome(int server) {
  Peer *peer = calloc(1, sizeof *peer);
  peer->file = accepted(server);
  peer->context = SSLCreateContext(NULL, kSSLServerSide, kSSLStreamType);
  check(SSLSetIOFuncs(peer->context, give, put) == noErr &&
        SSLSetConnection(peer->context, peer) == noErr &&
        SSLSetProtocolVersionMin(peer->context, kTLSProtocol12) == noErr &&
        SSLSetCertificate(peer->context, own) == noErr);
  peer->source =
      dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, peer->file, 0, queue);
  dispatch_source_set_event_handler(peer->source, ^{ serve(peer); });
  dispatch_source_set_cancel_handler(peer->source, ^{
    close(peer->file);
    CFRelease(peer->context);
    dispatch_release(peer->source);
    free(peer);
    if (kind == 'c') {
      total++;
      if (--left > 0) return begin();
    }
    printf("%lld\n", (long long)total);
    exit(0);
  });
  dispatch_resume(peer->source);
}

/* The library tells its end only when it is cancelled. */
static void end(void) {
  nw_connection_cancel(client);
  nw_release(client);
}
static void send_part(void) {
  if (kind == 's' && left-- == 0) return end();
  nw_connection_send(client, part, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, false,
                     ^(nw_error_t error) {
                       check(error == NULL);
                       if (kind == 's') send_part();
                     });
}
static void hear(void) {
  nw_connection_receive(
      client, 1, sizeof buffer,
      ^(dispatch_data_t data, nw_content_context_t context, bool complete,
        nw_error_t error) {
        check(data != NULL);
        size_t length = dispatch_data_get_size(data);
        total += length;
        if ((back += length) == 16) {
          back = 0;
          if (--left == 0) return end();
          send_part();
        }
        hear();
      });
}
static void begin(void) {
  client = nw_connection_create(endpoint, parameters);
  nw_connection_set_queue(client, queue);
  nw_connection_set_state_changed_handler(
      client, ^(nw_connection_state_t state, nw_error_t error) {
        check(state != nw_connection_state_failed &&
              state != nw_connection_state_waiting);
        if (state != nw_connection_state_ready) return;
        kind == 'c' ? end() : send_part();
        if (kind == 'm') hear();
      });
  nw_connection_start(client);
}
int64_t run(int64_t n, char work) {
  static char zeros[1 << 16];
  char port[8];
  kind = work;
  left = n;
  int server = listening();
  snprintf(port, sizeof port, "%d", ntohs(address.sin_port));
  identify();
  queue = dispatch_get_main_queue();
  endpoint = nw_endpoint_create_host("127.0.0.1", port);
  part = dispatch_data_create(zeros, kind == 's' ? sizeof zeros : 16, queue,
                              ^{});
  parameters = nw_parameters_create_secure_tcp(
      ^(nw_protocol_options_t tls) {
        sec_protocol_options_t options = nw_tls_copy_sec_protocol_options(tls);
        sec_protocol_options_set_min_tls_protocol_version(
            options, tls_protocol_version_TLSv12);
        sec_protocol_options_set_tls_resumption_enabled(options, false);
        sec_protocol_options_add_tls_application_protocol(options, "a");
        sec_protocol_options_set_verify_block(
            options,
            ^(sec_protocol_metadata_t data, sec_trust_t trust,
              sec_protocol_verify_complete_t complete) {
              complete(trusts(trust));
            },
            queue);
      },
      ^(nw_protocol_options_t tcp) { nw_tcp_options_set_no_delay(tcp, true); });
  dispatch_source_t source =
      dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, server, 0, queue);
  dispatch_source_set_event_handler(source, ^{ welcome(server); });
  dispatch_resume(source);
  begin();
  dispatch_main();
}
#else
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/ssl.h>
#include <sys/epoll.h>
/* One end of a connection. */
typedef struct End {
  SSL *session;
  int file;
  bool serves, connected, over;
} End;
static int queue;
static SSL_CTX *asks, *answers;
static const unsigned char protocols[] = {1, 'a'};
static int choose(SSL *session, const unsigned char **result,
                  unsigned char *size, const unsigned char *offered,
                  unsigned count, void *unused) {
  return SSL_select_next_proto((unsigned char **)result, size, protocols, 2,
                               offered, count) == OPENSSL_NPN_NEGOTIATED
             ? SSL_TLSEXT_ERR_OK
             : SSL_TLSEXT_ERR_NOACK;
}
static void identify(void) {
  BIO *text = BIO_new_mem_buf(certificate_text, -1);
  X509 *certificate = PEM_read_bio_X509(text, NULL, NULL, NULL);
  BIO *secret = BIO_new_mem_buf(key_text, -1);
  EVP_PKEY *key = PEM_read_bio_PrivateKey(secret, NULL, NULL, NULL);
  asks = SSL_CTX_new(TLS_method());
  answers = SSL_CTX_new(TLS_method());
  check(certificate && key && asks && answers);
  SSL_CTX_set_min_proto_version(asks, TLS1_2_VERSION);
  SSL_CTX_set_min_proto_version(answers, TLS1_2_VERSION);
  X509_STORE_add_cert(SSL_CTX_get_cert_store(asks), certificate);
  SSL_CTX_set_verify(asks, SSL_VERIFY_PEER, NULL);
  SSL_CTX_set_alpn_protos(asks, protocols, sizeof protocols);
  SSL_CTX_use_certificate(answers, certificate);
  check(SSL_CTX_use_PrivateKey(answers, key) == 1);
  SSL_CTX_set_alpn_select_cb(answers, choose, NULL);
  X509_free(certificate);
  EVP_PKEY_free(key);
  BIO_free(text);
  BIO_free(secret);
}
static End *begin(int file, bool serves) {
  End *end = calloc(1, sizeof *end);
  *end = (End){SSL_new(serves ? answers : asks), file, serves};
  SSL_set_fd(end->session, file);
  SSL_set_mode(end->session, SSL_MODE_ENABLE_PARTIAL_WRITE);
  if (serves) {
    SSL_set_accept_state(end->session);
  } else {
    SSL_set_connect_state(end->session);
    check(X509_VERIFY_PARAM_set1_ip_asc(SSL_get0_param(end->session),
                                        "127.0.0.1") == 1);
  }
  struct epoll_event event = {EPOLLIN | EPOLLOUT | EPOLLRDHUP | EPOLLET,
                              {.ptr = end}};
  check(epoll_ctl(queue, EPOLL_CTL_ADD, file, &event) == 0);
  return end;
}
static End *begin_client(void) {
  int on = 1, file = socket(AF_INET, SOCK_STREAM | SOCK_NONBLOCK, 0);
  setsockopt(file, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
  check(connect(file, (struct sockaddr *)&address, sizeof address) == 0 ||
        errno == EINPROGRESS);
  return begin(file, false);
}
static void leave(End *end) {
  SSL_shutdown(end->session);
  shutdown(end->file, SHUT_WR);
}
/* What a call on `end` gave, or zero if it has to wait. */
static int done(End *end, int result) {
  if (result > 0) return result;
  int error = SSL_get_error(end->session, result);
  if (error == SSL_ERROR_ZERO_RETURN) {
    end->over = true;
  } else {
    check(error == SSL_ERROR_WANT_READ || error == SSL_ERROR_WANT_WRITE);
  }
  return 0;
}
static void send_all(End *end) {
  static const char zeros[1 << 16];
  static int64_t rest = -1;
  if (rest < 0) rest = left * sizeof zeros;
  while (rest > 0) {
    int size = (rest - 1) % sizeof zeros + 1;
    int count = done(end, SSL_write(end->session, zeros, size));
    if (count == 0) return;
    rest -= count;
  }
  if (left > 0) leave(end);
  left = 0;
}
static void start(End *end) {
  static const char zeros[16];
  if (end->serves) return;
  if (kind == 'c') leave(end);
  if (kind == 'm') SSL_write(end->session, zeros, sizeof zeros);
}
static void hear(End *end) {
  int count;
  while ((count = done(end, SSL_read(end->session, buffer, sizeof buffer)))) {
    if (kind == 's') {
      total += count;
    } else if (end->serves) {
      check(SSL_write(end->session, buffer, count) == count);
    } else {
      total += count;
      if ((back += count) < 16) continue;
      back = 0;
      --left > 0 ? start(end) : leave(end);
    }
  }
}
/* Whether the last connection ended. */
static bool advance(End *end) {
  if (!end->connected) {
    if (done(end, SSL_do_handshake(end->session)) == 0) return false;
    end->connected = true;
    start(end);
  }
  if (kind == 's' && !end->serves) send_all(end);
  hear(end);
  if (!end->over) return false;
  bool serves = end->serves;
  if (serves) leave(end);
  SSL_free(end->session);
  close(end->file);
  free(end);
  if (serves) return false;
  if (kind != 'c') return true;
  total++;
  if (--left == 0) return true;
  begin_client();
  return false;
}
int64_t run(int64_t n, char work) {
  kind = work;
  left = n;
  int server = listening();
  queue = epoll_create1(EPOLL_CLOEXEC);
  struct epoll_event accepts = {EPOLLIN, {.ptr = NULL}};
  epoll_ctl(queue, EPOLL_CTL_ADD, server, &accepts);
  identify();
  begin_client();
  for (;;) {
    struct epoll_event events[8];
    int count = epoll_wait(queue, events, 8, -1);
    bool isOver = false;
    for (int i = 0; i < count; i++) {
      End *end = events[i].data.ptr;
      if (end == NULL) {
        begin(accepted(server), true);
      } else if (advance(end)) {
        isOver = true;
      }
    }
    if (isOver) return total;
  }
}
#endif
```
