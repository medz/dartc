/// What `pthread_sigmask` takes to set the signals that a thread blocks.
const _setMask = 3;

/// Where the error of the last call of the system is.
@Native<Int64 Function()>(symbol: '__error')
external int _errorAddress();
