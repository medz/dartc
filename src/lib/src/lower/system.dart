import 'package:dartc_compiler/lir.dart';
import 'package:dartc_compiler/native.dart' show HeapEntry, linuxMainStack;

/// The system functions that lowered code may call.
final systemFunctions = {
  linuxMainStack: LirSignature([], .i64),
  for (final service in HeapEntry.values)
    service.symbol: LirSignature(
      List.filled(service.words, .i64),
      switch (service.result) {
        .none => null,
        .word => .i64,
        .reference => .ref,
      },
    ),
  'exit': LirSignature([.i64]),

  /// write(descriptor, address, count).
  'write': LirSignature([.i64, .ptr, .i64], .i64),
  'send': LirSignature([.i64, .ptr, .i64, .i64], .i64),
  'close': LirSignature([.i64], .i64),
  'getaddrinfo': LirSignature([.ptr, .ptr, .ptr, .ptr], .i64),
  'freeaddrinfo': LirSignature([.ptr]),

  /// gcvt(value, digits, address), the address.
  'gcvt': LirSignature([.f64, .i64, .ptr], .ptr),

  /// snprintf(address, size, format, digits, value), the number of bytes.
  'snprintf': LirSignature([.ptr, .i64, .ptr, .i64, .f64], .i64, true),

  // The driver supplies these local definitions to both entry paths.
  for (final name in const [
    'sine',
    'cosine',
    'tangent',
    'arcSine',
    'arcCosine',
    'arcTangent',
    'exponential',
    'logarithm',
  ])
    'dartc:math.$name': LirSignature([.f64], .f64),
  for (final name in const ['arcTangent2', 'power', 'modulo'])
    'dartc:math.$name': LirSignature([.f64, .f64], .f64),

  /// strtod(address, end).
  'strtod': LirSignature([.ptr, .ptr], .f64),

  /// clock_gettime_nsec_np(clock), nanoseconds.
  'clock_gettime_nsec_np': LirSignature([.i64], .i64),

  /// localtime_r(seconds, result), the result.
  'localtime_r': LirSignature([.ptr, .ptr], .ptr),

  /// usleep(microseconds).
  'usleep': LirSignature([.i64]),

  /// 32 random bits; others are unknown.
  'arc4random': LirSignature([], .i64),

  /// The address of the 32-bit error number, on macOS and on Linux.
  '__error': LirSignature([], .ptr),
  '__errno_location': LirSignature([], .ptr),

  /// clock_gettime(clock, seconds and nanoseconds).
  'clock_gettime': LirSignature([.i64, .ptr], .i64),

  /// getrandom(address, bytes, flags).
  'getrandom': LirSignature([.ptr, .i64, .i64], .i64),

  /// pthread_getattr_np(thread, attributes), then the start and size of the
  /// stack that those tell.
  'pthread_getattr_np': LirSignature([.i64, .ptr], .i64),
  'pthread_attr_getstack': LirSignature([.ptr, .ptr, .ptr], .i64),
  'pthread_attr_destroy': LirSignature([.ptr], .i64),

  /// mmap(address, bytes, protection, flags, descriptor, offset).
  'mmap': LirSignature(List.filled(6, .i64), .i64),

  /// munmap(address, bytes).
  'munmap': LirSignature([.i64, .i64], .i64),

  /// bzero(address, bytes).
  'bzero': LirSignature([.i64, .i64]),

  'pthread_self': LirSignature([], .i64),
  'abort': LirSignature([]),
  'calloc': LirSignature([.i64, .i64], .ptr),
  'malloc': LirSignature([.i64], .ptr),
  'free': LirSignature([.ptr]),

  /// memcpy(to, from, bytes).
  'memcpy': LirSignature([.ptr, .ptr, .i64]),

  'pthread_mutex_lock': LirSignature([.ptr]),
  'pthread_mutex_init': LirSignature([.ptr, .ptr], .i64),
  'pthread_mutex_destroy': LirSignature([.ptr], .i64),
  'pthread_cond_init': LirSignature([.ptr, .ptr], .i64),
  'pthread_cond_destroy': LirSignature([.ptr], .i64),

  /// What each thread has of its own.
  'pthread_key_create': LirSignature([.ptr, .ptr], .i64),
  'pthread_getspecific': LirSignature([.i64], .ptr),
  'pthread_setspecific': LirSignature([.i64, .ptr], .i64),

  /// pthread_create(thread, attributes, start, argument), and letting it end
  /// by itself.
  'pthread_create': LirSignature([.ptr, .ptr, .ptr, .ptr], .i64),
  'pthread_detach': LirSignature([.i64], .i64),
  'pthread_mutex_unlock': LirSignature([.ptr]),
  'pthread_cond_signal': LirSignature([.ptr]),
  'pthread_cond_broadcast': LirSignature([.ptr]),

  /// pthread_cond_wait(condition, mutex), and with a time.
  'pthread_cond_wait': LirSignature([.ptr, .ptr]),
  'pthread_cond_timedwait': LirSignature([.ptr, .ptr, .ptr]),
  'pthread_cond_timedwait_relative_np': LirSignature([.ptr, .ptr, .ptr]),

  /// The end of a thread's stack, and its size.
  'pthread_get_stackaddr_np': LirSignature([.i64], .i64),
  'pthread_get_stacksize_np': LirSignature([.i64], .i64),

  /// signal(number, handler).
  'signal': LirSignature([.i64, .i64], .i64),
};

/// Calls a function of [systemFunctions].
Call callSystem(String name, Iterable<LirValue> arguments) =>
    Call(name, systemFunctions[name]!, arguments);
