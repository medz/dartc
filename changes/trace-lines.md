### ✨ New

- **A frame of a stack trace names its source and line.** `#0 dig` is `#0 dig (main.dart:2)` now, with a `package:` or `dart:` source as its URI and a file by its name alone. A function that became part of its caller keeps its frame, and so does one whose call never returns. A program that records traces grows by up to about a tenth. Columns are not told.
