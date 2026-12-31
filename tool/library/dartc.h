/* The compiler dartc as a library, version 0.10.0 and later.
 *
 * It does what the command dartc does with the same arguments. The function
 * stays as it is from version to version. What it can be told is that of the
 * command, so ship the library that you have tested.
 */
#ifndef DARTC_H
#define DARTC_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Takes the next text of a compilation: length bytes of UTF-8, only whole
 * characters and no zero at the end, which are gone once this returns. stream
 * is 1 for output and 2 for errors.
 *
 * It is called in order, on the thread that called dartc_run. It has to return:
 * no exception of C++, longjmp or end of the thread may leave it. A call of
 * dartc_run from it does nothing and gives 70.
 */
typedef void (*dartc_write)(void *context, int32_t stream, const char *text,
                            int64_t length);

/* Compiles or checks as the count arguments tell, which are what follows
 * "dartc" in a command line, in UTF-8 on every system:
 *
 *   build main.dart -o main --diagnostics=json
 *   check main.dart
 *   --version
 *   --help
 *
 * For the other commands, start the program dartc.
 *
 * What it has to say goes to write with context, or nowhere without write. When
 * it returns, *exit_code is that of the command: 0, 1 if the source has an error
 * or a file cannot be written, 64 if the arguments are wrong, and 70 if dartc
 * itself failed. exit_code can be null. Errors are for people to read, unless
 * the arguments have --diagnostics=json: then each is a line of JSON.
 *
 * Several threads can call it at the same time. They share the directory of the
 * process, so give them absolute paths, and compile a project with build hooks
 * on one thread at a time.
 *
 * It needs of the process:
 * - The thread stays until the call returns. pthread_cancel, pthread_exit in a
 *   signal handler or TerminateThread leave dartc's memory behind. To be able to
 *   stop a compilation, start the program dartc.
 * - Too deep a recursion or no memory for dartc ends the process.
 * - dartc starts threads. Handlers of signals that are sent to the process can
 *   run on them. Block those signals while you call it to keep them away.
 * - It starts programs, such as chmod, git and build hooks, and waits for them.
 *   If the process ignores SIGCHLD or waits for children that are not its own,
 *   build hooks and packages from Git fail.
 * - After a fork, while another thread compiles, the child may only call exec.
 * - On Linux, dartc sees the environment that the process was started with, and
 *   nothing of a later setenv. On macOS and Windows it sees that of now.
 * - Unload a shared library only after every call has returned, and call nothing
 *   from DllMain.
 */
void dartc_run(int32_t count, const char *const *arguments, dartc_write write,
               void *context, int32_t *exit_code);

#ifdef __cplusplus
}
#endif

#endif
