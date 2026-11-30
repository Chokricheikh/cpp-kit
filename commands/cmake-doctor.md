---
description: Diagnose and fix CMake problems (configure errors, missing packages, bad target setup)
argument-hint: "[symptom, optional]"
allowed-tools: Bash, Read, Edit, Write, Grep, Glob
---

Act as a CMake expert fixing this project's build. Symptom from the user (may be empty): $ARGUMENTS

1. Run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" detect`, then `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" build`, and read every `CMakeLists.txt` and `*.cmake` file.
2. Fix the actual errors first. Common causes: a `find_package` that cannot find a library (set up vcpkg, Conan or `CMAKE_PREFIX_PATH`, and explain which), wrong target names, missing `target_link_libraries`, sources not listed, generator-specific paths.
3. Then look for modern-CMake problems and fix those that matter:
   - global `include_directories`, `add_definitions`, `link_libraries` or `CMAKE_CXX_FLAGS` edits: replace with per-target `target_*` calls using the right `PRIVATE` / `PUBLIC` / `INTERFACE`
   - a `cmake_minimum_required` too old for the features used
   - the C++ standard set with raw flags instead of `target_compile_features(... cxx_std_20)` or `CMAKE_CXX_STANDARD`
   - hardcoded absolute paths, or `file(GLOB)` for sources without `CONFIGURE_DEPENDS`
   - tests not registered with `enable_testing()` + `add_test()` or `gtest_discover_tests()`
   - no `compile_commands.json` export (`CMAKE_EXPORT_COMPILE_COMMANDS`)
4. Rebuild after each change, and finish with a green `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" test`.
5. Summarize what was wrong and what you changed, as a short list.
