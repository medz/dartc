### ✨ New

- **With `dartc:thread`, isolates that share memory wait for each other without messages.** One sleeps with `waitInt64` until another has changed a word and calls `wake`, and a `Mutex` in a word lets in one at a time. To lock and unlock it while nobody else does takes as long as in C. This is an experiment, and works only with dartc.
