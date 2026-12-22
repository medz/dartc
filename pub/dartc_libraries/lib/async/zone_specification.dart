part of 'async.dart';

typedef ZoneCallback<R> = R Function();
typedef ZoneUnaryCallback<R, T> = R Function(T);
typedef ZoneBinaryCallback<R, T1, T2> = R Function(T1, T2);

typedef HandleUncaughtErrorHandler = void Function(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  Object error,
  StackTrace stackTrace,
);
typedef RunHandler = R Function<R>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function() f,
);
typedef RunUnaryHandler = R Function<R, T>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function(T arg) f,
  T arg,
);
typedef RunBinaryHandler = R Function<R, T1, T2>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function(T1 arg1, T2 arg2) f,
  T1 arg1,
  T2 arg2,
);
typedef RegisterCallbackHandler = ZoneCallback<R> Function<R>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function() f,
);
typedef RegisterUnaryCallbackHandler = ZoneUnaryCallback<R, T> Function<R, T>(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  R Function(T arg) f,
);
typedef RegisterBinaryCallbackHandler =
    ZoneBinaryCallback<R, T1, T2> Function<R, T1, T2>(
      Zone self,
      ZoneDelegate parent,
      Zone zone,
      R Function(T1 arg1, T2 arg2) f,
    );
typedef ErrorCallbackHandler = AsyncError? Function(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  Object error,
  StackTrace? stackTrace,
);
typedef ScheduleMicrotaskHandler = void Function(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  void Function() f,
);
typedef CreateTimerHandler = Timer Function(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  Duration duration,
  void Function() f,
);
typedef CreatePeriodicTimerHandler = Timer Function(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  Duration period,
  void Function(Timer timer) f,
);
typedef PrintHandler = void Function(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  String line,
);
typedef ForkHandler = Zone Function(
  Zone self,
  ZoneDelegate parent,
  Zone zone,
  ZoneSpecification? specification,
  Map<Object?, Object?>? zoneValues,
);

/// What a zone does itself. It inherits the rest from its parent.
final class const ZoneSpecification({
  final HandleUncaughtErrorHandler? handleUncaughtError,
  final RunHandler? run,
  final RunUnaryHandler? runUnary,
  final RunBinaryHandler? runBinary,
  final RegisterCallbackHandler? registerCallback,
  final RegisterUnaryCallbackHandler? registerUnaryCallback,
  final RegisterBinaryCallbackHandler? registerBinaryCallback,
  final ErrorCallbackHandler? errorCallback,
  final ScheduleMicrotaskHandler? scheduleMicrotask,
  final CreateTimerHandler? createTimer,
  final CreatePeriodicTimerHandler? createPeriodicTimer,
  final PrintHandler? print,
  final ForkHandler? fork,
}) {
  new from(
    ZoneSpecification other, {
    HandleUncaughtErrorHandler? handleUncaughtError,
    RunHandler? run,
    RunUnaryHandler? runUnary,
    RunBinaryHandler? runBinary,
    RegisterCallbackHandler? registerCallback,
    RegisterUnaryCallbackHandler? registerUnaryCallback,
    RegisterBinaryCallbackHandler? registerBinaryCallback,
    ErrorCallbackHandler? errorCallback,
    ScheduleMicrotaskHandler? scheduleMicrotask,
    CreateTimerHandler? createTimer,
    CreatePeriodicTimerHandler? createPeriodicTimer,
    PrintHandler? print,
    ForkHandler? fork,
  }) : this(
         handleUncaughtError: handleUncaughtError ?? other.handleUncaughtError,
         run: run ?? other.run,
         runUnary: runUnary ?? other.runUnary,
         runBinary: runBinary ?? other.runBinary,
         registerCallback: registerCallback ?? other.registerCallback,
         registerUnaryCallback:
             registerUnaryCallback ?? other.registerUnaryCallback,
         registerBinaryCallback:
             registerBinaryCallback ?? other.registerBinaryCallback,
         errorCallback: errorCallback ?? other.errorCallback,
         scheduleMicrotask: scheduleMicrotask ?? other.scheduleMicrotask,
         createTimer: createTimer ?? other.createTimer,
         createPeriodicTimer: createPeriodicTimer ?? other.createPeriodicTimer,
         print: print ?? other.print,
         fork: fork ?? other.fork,
       );
}
