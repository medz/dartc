### 🐛 Fixes

- **A package without a version in `package_graph.json` no longer stops the build.** Only a program with build hooks needs one, that of `package:hooks`, and the message names the hook if it is missing ([#1017](https://github.com/medz/dartc/issues/1017)).
