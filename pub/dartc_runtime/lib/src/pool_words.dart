/// Where the pool of threads has what the functions in LIR and those in Dart
/// read.
library;

/// A pool begins with its lock. A pthread_mutex_t takes up to 64 bytes and a
/// pthread_cond_t 48.
const poolReady = 64, poolDone = 112;
const poolOpened = 160, poolClosing = 168, poolBusy = 176;
const poolHead = 184, poolLive = 192;
const poolBatch = 200, poolUnclaimed = 208, poolOutstanding = 216;
const poolStripes = 224, poolPermits = 232;
const poolNextSample = 240, poolAvailable = 248;
const poolWords = 32;

/// A thread of the pool has the handle that the system gave for it here.
const workerPlace = 16, workerBytes = 32;

/// A job begins with the address of its code. After its slices follow the
/// arguments of a call. The caller lends it to a batch until that is done.
const jobResult = 8, jobUpper = 16, jobPieces = 24, jobArguments = 32;

/// A range of a job begins with its address.
const rangeFirst = 8, rangePast = 16;
