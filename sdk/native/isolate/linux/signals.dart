/// What `pthread_sigmask` takes to set the signals that a thread blocks.
const _setMask = 2;

/// Where the error of the last call of the system is.
@Native<Int64 Function()>(symbol: '__errno_location')
external int _errorAddress();
