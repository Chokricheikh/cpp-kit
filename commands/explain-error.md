---
description: Decode a scary C++ compiler or linker error into plain language and fix it
argument-hint: "[paste the error, or leave empty to use the last build]"
allowed-tools: Bash, Read, Edit, Grep, Glob
---

The user wants to understand a C++ compiler or linker error.

Error text: $ARGUMENTS

If no error was pasted, run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" build` and use its output.

Then:
1. **Find the one line that matters.** Template errors can be hundreds of lines long. Find the first `error:` and the user's own source line in the "required from" / "see reference to" chain, not the line inside the standard library.
2. **Say what it means in one or two plain sentences**, without jargon. For example: "You are copying a `std::unique_ptr`, which can only be moved."
3. **Show the exact fix** as a small before/after of the user's code.
4. **Name the pattern** in one line so they recognize it next time. Typical patterns: missing `#include`, const-correctness, deleted copy constructor, ambiguous overload, ODR violation or multiple definition, unresolved external (source file or library missing from the build, `extern "C"` mismatch, virtual function declared but never defined), template argument deduction failure, incomplete type.
5. Apply the fix if it is in the user's code, and rebuild to confirm.
