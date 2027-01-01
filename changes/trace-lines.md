### ✨ New

- **With `dartc run` and `dartc test`, a stack trace names the source and line of each call**, so a failed `expect` tells where it is. A function that became part of its caller is in it, too. After an `await` the trace goes on with `<asynchronous suspension>` and each body that waits. What `dartc build` makes stays as it was ([#1065](https://github.com/medz/dartc/issues/1065)).
