/// Where the error of the last call of the system is.
@Native<Int64 Function()>(symbol: '__errno_location')
external int _errorAddress();
