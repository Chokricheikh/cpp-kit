---
description: Find and fix the cause of a crash from a stack trace, core dump or crash log
argument-hint: "[paste the stack trace / crash output]"
allowed-tools: Bash, Read, Edit, Grep, Glob
---

The user's program crashed. Crash information: $ARGUMENTS

If nothing was pasted, ask for the stack trace, or help the user get one:
- Linux: `gdb -batch -ex run -ex bt --args ./program args`, or `coredumpctl gdb`
- macOS: `lldb --batch -o run -o bt -- ./program args`
- Windows: run it under the Visual Studio debugger, open the `.dmp` file in Visual Studio, or use `cdb -g -G -c "kp;q" program.exe`
- Any platform: `/cpp-kit:sanitize` often turns a random crash into an exact report.

Then:
1. Find the first frame in the user's own code (skip libc, the STL, Qt and runtime frames).
2. Read that code and its callers, and identify the real cause: null or dangling pointer, use-after-free, out-of-bounds index, iterator invalidation, uncaught exception, stack overflow from recursion, double delete, data race, a Qt object deleted while a signal is still pending…
3. Explain it in two or three sentences, pointing to the exact lines.
4. Fix the cause, not the symptom: no blanket null checks or try/catch blocks that just swallow the problem.
5. If possible, add a test that reproduces the crash, and run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" test`.
