import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart';

import 'code.dart';
import 'system.dart';

const lookupEntrySymbol = '.lookupHost';

/// The POSIX worker for dart:io. Its request holds the socket, the C name,
/// the status, the addrinfo hints and the result pointer, in that order.
LirFunction lookupEntry(OperatingSystem system) {
  final code = Code([.ptr]), request = code.parameters.single;
  final zero = code.number(0), socket = code.load(.i64, request);
  final name = code.load(.ptr, request, 8), result = code.at(request, 72);
  final status = code.add(
    callSystem('getaddrinfo', [
      name,
      code.at(zero),
      code.at(request, 24),
      result,
    ]),
  );
  code.store(.i32, request, status, 16);
  code.add(callSystem('free', [name]));
  code.when(code.compare(.eq, code.load(.i32, request, 16), zero), () {
    final first = code.load(.ptr, result);
    code.whileNotZero(first, (info) {
      final address = code.load(.ptr, info, system == .macos ? 32 : 24);
      code.add(
        callSystem('send', [socket, address, code.load(.u32, info, 16), zero]),
      );
      return code.load(.ptr, info, 40);
    });
    code.add(callSystem('freeaddrinfo', [first]));
  });
  code.add(
    callSystem('send', [socket, code.at(request, 16), code.number(4), zero]),
  );
  code.add(callSystem('close', [socket]));
  code.add(callSystem('free', [request]));
  code.block.end(Return(code.at(zero)));
  return code.function(lookupEntrySymbol, LirSignature([.ptr], .ptr));
}
