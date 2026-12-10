import 'package:dartc_compiler/driver.dart';
import 'package:test/test.dart';

import '../support/compiler.dart';
import '../support/hosts.dart';

/// A timer releases the resolver by writing a byte to a file named after the host.
/// Each query returns its own error so a result sent to the wrong Future shows.
const _resolver = r'''
#include <fcntl.h>
#include <netdb.h>
#include <unistd.h>

#ifdef __APPLE__
#define RESOLVE gated_lookup
#else
#define RESOLVE getaddrinfo
#endif
int RESOLVE(const char *host, const char *port, const struct addrinfo *hints,
            struct addrinfo **result) {
  for (int tries = 0; tries < 3000; ++tries) {
    int fd = open(host, O_RDONLY);
    if (fd >= 0) {
      char token;
      int received = read(fd, &token, 1);
      close(fd);
      if (received == 1) return -7000 - (token - '0');
    }
    usleep(1000);
  }
  return EAI_AGAIN;
}
#ifdef __APPLE__
__attribute__((used, section("__DATA,__interpose")))
static const struct { void *replacement, *original; } interposition =
    {(void *)gated_lookup, (void *)getaddrinfo};
#endif
''';

const _program = r'''
import 'dart:async';
import 'dart:io';

Future<int> query(int id, String host) async {
  try {
    if (id == 0) {
      await InternetAddress.lookup(host);
    } else {
      await Socket.connect(host, 80, sourceAddress: InternetAddress.loopbackIPv4);
    }
    return 0;
  } on SocketException catch (error) {
    return error.osError!.errorCode;
  }
}

Future<void> main() async {
  for (final first in [0, 1]) {
    final names = [for (final id in [0, 1]) 'gate-$first-$id'];
    final pending = [for (final id in [0, 1]) query(id, names[id])];
    for (final id in [first, 1 - first]) {
      Timer.run(() => File(names[id]).writeAsStringSync('$id'));
      print(await pending[id]);
      File(names[id]).deleteSync();
    }
  }
}
''';

Future<void> checkDns() async {
  final directory = writeSources({'main.dart': _program}).path;
  for (final host in Host.all) {
    final library = '$directory/resolver';
    await host.buildLibrary(_resolver, library);
    final program = '$directory/program';
    writeProgram(
      await compileProgram(
        '$directory/main.dart',
        CompileOptions(target: host.target),
      ),
      program,
    );
    final run = await host.run(
      program,
      place: directory,
      limit: const Duration(seconds: 10),
      environment: {
        host.isLinux ? 'LD_PRELOAD' : 'DYLD_INSERT_LIBRARIES': library,
      },
    );
    expect(run, (
      code: 0,
      output: '-7000\n-7001\n-7001\n-7000\n',
      errors: '',
    ), reason: '${host.target}');
  }
}
