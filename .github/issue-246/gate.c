#include <pthread.h>

// One guard for the complete library. Both native implementations use
// the platform's static initializer and hold it over each public call.
__attribute__((visibility("hidden"))) pthread_mutex_t gate =
    PTHREAD_MUTEX_INITIALIZER;
