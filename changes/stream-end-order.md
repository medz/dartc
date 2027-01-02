### 🐛 Fixes

- **A canceled listener gets no more events.** If `onCancel` of a `StreamController` returned a future, an error that canceled the subscription or the end of a synchronous stream was still delivered after the program had canceled it too.
- **Canceling during `addStream` runs `onCancel` after the added stream has ended.** It ran before that, and if it threw, its error was also reported as uncaught.
