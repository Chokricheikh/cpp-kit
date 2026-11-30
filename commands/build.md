---
description: Build the C++ project (and run its tests), then fix every error
argument-hint: "[test]"
allowed-tools: Bash, Read, Edit, Grep, Glob
---

Build the project with cpp-kit. It finds the build system (CMake, qmake/Qt, Meson, MSBuild, Make) and reuses an existing build directory when there is one:

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" build
```

If `$ARGUMENTS` contains "test", run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" test` instead, which also runs the tests.

If it fails:
1. Read the "First errors" section. The first error is usually the real one; later errors often cascade from it.
2. Open the file and line, understand the cause, and fix it properly.
3. Rebuild until it is green. If the summary is not enough, read the full log whose path is printed at the end.

Rules: never comment out code, add casts, `#pragma warning(disable)`, `-w` or other flag changes to silence errors, and never delete or weaken tests. If an error is outside the code you were asked to touch and predates your change, tell the user.
