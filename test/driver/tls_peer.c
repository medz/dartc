// A loopback TLS peer for observing the negotiated secrets and renegotiation
// independently from Dart. No keys leave the pipe between the test programs.
#include <arpa/inet.h>
#include <assert.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
#ifdef __APPLE__
#include "tls_peer_exporter.h"
#endif

typedef void *Ptr;
#define BIND(type, name, args)                                                 \
  type(*name) args = dlsym(lib, #name);                                        \
  assert(name)

static void hex(const unsigned char *bytes, size_t length) {
  for (size_t i = 0; i < length; ++i)
    printf("%02x", bytes[i]);
}

static void log_key(const void *unused, const char *line) { puts(line); }

int main(int argc, char **argv) {
  assert(argc == 3);
#ifdef __APPLE__
  Ptr lib = dlopen("/usr/lib/libssl.48.dylib", RTLD_NOW);
  if (!lib)
    lib = dlopen("/usr/lib/libssl.46.dylib", RTLD_NOW);
#else
  Ptr lib = dlopen("libssl.so.3", RTLD_NOW);
#endif
  assert(lib);
  BIND(Ptr, TLS_method, (void));
  BIND(Ptr, SSL_CTX_new, (Ptr));
  BIND(long, SSL_CTX_ctrl, (Ptr, int, long, Ptr));
  BIND(int, SSL_CTX_use_certificate_chain_file, (Ptr, const char *));
  BIND(int, SSL_CTX_use_PrivateKey_file, (Ptr, const char *, int));
  BIND(int, SSL_CTX_load_verify_locations, (Ptr, const char *, const char *));
  BIND(int, SSL_CTX_set_session_id_context,
       (Ptr, const unsigned char *, unsigned));
  BIND(Ptr, SSL_new, (Ptr));
  BIND(int, SSL_set_fd, (Ptr, int));
  BIND(int, SSL_accept, (Ptr));
  BIND(int, SSL_read, (Ptr, Ptr, int));
  BIND(int, SSL_peek, (Ptr, Ptr, int));
  BIND(int, SSL_get_error, (Ptr, int));
  BIND(int, SSL_renegotiate_pending, (Ptr));
  BIND(int, SSL_write, (Ptr, const void *, int));
  BIND(int, SSL_shutdown, (Ptr));
  BIND(int, SSL_renegotiate, (Ptr));
  BIND(int, SSL_do_handshake, (Ptr));
  BIND(void, SSL_set_verify, (Ptr, int, Ptr));
  BIND(size_t, SSL_get_client_random, (Ptr, unsigned char *, size_t));
  BIND(Ptr, SSL_get_session, (Ptr));
  BIND(size_t, SSL_SESSION_get_master_key, (Ptr, unsigned char *, size_t));
  Ptr context = SSL_CTX_new(TLS_method());
  const unsigned char session_id = 1;
  assert(SSL_CTX_set_session_id_context(context, &session_id, 1) == 1);
  // The second handshake requests a new identity and must be a full handshake.
  uint64_t (*set_options)(Ptr, uint64_t) = dlsym(lib, "SSL_CTX_set_options");
  if (set_options)
    set_options(context, 0x10000);
  else
    SSL_CTX_ctrl(context, 32, 0x10000, NULL);
  int version = atoi(argv[1]), renegotiate = atoi(argv[2]);
  long minimum = SSL_CTX_ctrl(context, 123, version, NULL);
  if (!minimum && version == 0x304) {
    puts("TLS 1.3 unavailable");
    return 0;
  }
  assert(minimum == 1);
  assert(SSL_CTX_ctrl(context, 124, version, NULL) == 1);
  assert(SSL_CTX_use_certificate_chain_file(context, "server.pem") == 1);
  assert(SSL_CTX_use_PrivateKey_file(context, "server_key.pem", 1) == 1);
  assert(SSL_CTX_load_verify_locations(context, "ca.pem", NULL) == 1);
  if (version == 0x304) {
    void (*logger)(Ptr, void (*)(const void *, const char *)) =
        dlsym(lib, "SSL_CTX_set_keylog_callback");
    if (logger)
      logger(context, log_key);
  }
  int listener = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in address = {.sin_family = AF_INET,
                                .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  assert(bind(listener, (struct sockaddr *)&address, sizeof(address)) == 0);
  assert(listen(listener, 1) == 0);
  socklen_t length = sizeof(address);
  assert(getsockname(listener, (struct sockaddr *)&address, &length) == 0);
  printf("%d\n", ntohs(address.sin_port));
  fflush(stdout);
  int fd = accept(listener, NULL, NULL);
  close(listener);
#ifdef __APPLE__
  unsigned char hello[43];  // Record, handshake header, legacy version and random.
  if (version == 0x304) {
    assert(recv(fd, hello, sizeof(hello), MSG_PEEK | MSG_WAITALL) == sizeof(hello));
    assert(hello[0] == 22 && hello[5] == 1);
  }
#endif
  Ptr ssl = SSL_new(context);
  assert(SSL_set_fd(ssl, fd) == 1);
  if (renegotiate == 2) {
    SSL_set_verify(ssl, 3, NULL);
    // The client declines the peer in its certificate callback.
    return SSL_accept(ssl) == 1 ? 2 : 0;
  }
  if (SSL_accept(ssl) != 1)
    return 1;
  unsigned char byte;
  if (SSL_read(ssl, &byte, 1) != 1)
    return 1;
  if (version == 0x303) {
    unsigned char random[32], secret[48];
    assert(SSL_get_client_random(ssl, random, sizeof(random)) == 32);
    assert(SSL_SESSION_get_master_key(SSL_get_session(ssl), secret,
                                      sizeof(secret)) == 48);
    printf("CLIENT_RANDOM ");
    hex(random, sizeof(random));
    putchar(' ');
    hex(secret, sizeof(secret));
    putchar('\n');
  }
  if (renegotiate) {
    SSL_set_verify(ssl, 3,
                   NULL); // Request and require a fresh client certificate.
    if (SSL_renegotiate(ssl) != 1 || SSL_do_handshake(ssl) != 1)
      return 1;
    puts("RENEGOTIATING");
    // Consume handshake records before writing any further application data.
    int flags = fcntl(fd, F_GETFL);
    assert(fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0);
    do {
      int n = SSL_peek(ssl, &byte, 1), error = SSL_get_error(ssl, n);
      if (n <= 0 && error != 2 && error != 3)
        return 1;
      if (!SSL_renegotiate_pending(ssl))
        break;
      struct pollfd wait = {.fd = fd, .events = error == 3 ? POLLOUT : POLLIN};
      if (poll(&wait, 1, 5000) != 1)
        return 1;
    } while (1);
    assert(fcntl(fd, F_SETFL, flags) == 0);
  }
  if (SSL_write(ssl, &byte, 1) != 1 || SSL_read(ssl, &byte, 1) != 1)
    return 1;
  if (renegotiate) {
    Ptr (*peer)(Ptr) = dlsym(lib, "SSL_get1_peer_certificate");
    if (!peer)
      peer = dlsym(lib, "SSL_get_peer_certificate");
    if (!peer(ssl))
      return 1;
  }
  if (SSL_write(ssl, &byte, 1) != 1)
    return 1;
#ifdef __APPLE__
  if (version == 0x304 && !dlsym(lib, "SSL_CTX_set_keylog_callback"))
    check_exporter(lib, ssl, hello + 11);
#endif
  SSL_shutdown(ssl);
  close(fd);
  return 0;
}
