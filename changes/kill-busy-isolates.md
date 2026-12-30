### 🐛 Fixes

- **`kill(priority: Isolate.immediate)` ends an isolate that is busy.** One in a loop such as `while (true) {}` went on for ever, and so did a program that waited for its end. This worked up to 0.7.0. Only programs that ask for this priority pay for it: loops that count to the length of a list are as fast as before, and others take up to a third longer. A compilation with sass runs 3.5% more instructions ([#1057](https://github.com/medz/dartc/issues/1057)).
- **Nothing more happens in an isolate after `kill` once the current event is over.** Timers that were already due still ran. A pause and other requests also take effect before them now ([#1056](https://github.com/medz/dartc/issues/1056)).
