---
description: Hunt memory bugs and undefined behavior with AddressSanitizer + UBSan, then fix them
allowed-tools: Bash, Read, Edit, Grep, Glob
---

Run the project's tests under sanitizers:

```
bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" sanitize
```

It builds into `build-sanitize/` with AddressSanitizer and UndefinedBehaviorSanitizer (GCC/Clang), or AddressSanitizer (MSVC), and runs the tests.

For every report:
1. Read it top-down: the error type (heap-buffer-overflow, use-after-free, stack-use-after-return, memory leak, signed integer overflow, misaligned access, null dereference…), then the first stack frame in the user's code, then where the memory was allocated and freed.
2. Explain the bug to the user in one sentence.
3. Fix the root cause. Prefer ownership fixes (RAII, smart pointers, containers, `std::span`, correct lifetimes) over adding checks that hide the symptom.
4. Re-run the sanitizer until it is clean, then run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" test` to make sure the normal build still passes.

If there are no tests, say so and offer to write a small test that exercises the code the user cares about, then run it under the sanitizer.
