### 🐛 Fixes

- **Waiting for the end of a stream works from any zone.** `StreamController.close()` and `done` never completed if the controller was made in a zone that ran no microtasks, as the clock of a widget test, and neither did canceling a stream within one. The zone that sends an event now decides when it is delivered, not that of the listener ([#1132](https://github.com/medz/dartc/issues/1132)).
- **A stream can be closed while it is canceled.** Canceling never completed if `onCancel` of a `StreamController` returned its `close()`.
