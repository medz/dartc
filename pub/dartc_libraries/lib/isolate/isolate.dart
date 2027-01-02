/// Isolates, which share no memory that a program can change, and the ports
/// through which they send each other copies of objects.
library dart.isolate;

export 'package:dartc_libraries/isolate/internal.dart'
    hide
        closeNativePort,
        nativePortOf,
        openConcurrentNativePort,
        openNativePort,
        portOf,
        postCObject,
        postInteger,
        restore;
