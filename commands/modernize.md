---
description: Upgrade old C++ to modern C++17/20 safely, in small verified steps
argument-hint: "[files or folder, optional]"
allowed-tools: Bash, Read, Edit, Grep, Glob
---

Modernize this C++ code: $ARGUMENTS

If no files were given, ask the user which files or folder to start with. Never rewrite a whole codebase at once.

Work in small steps, and after each step run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" test`. Never change behavior.

In order of value:
1. **Ownership**: raw `new`/`delete` become `std::unique_ptr` / `std::make_unique`, containers or plain values; manual cleanup becomes RAII.
2. **Safety**: C arrays and pointer+size pairs become `std::array`, `std::vector` or `std::span`; `NULL`/`0` become `nullptr`; C casts become named casts; `sprintf`/`strcpy` become `std::format` / `std::string`.
3. **Clarity**: `override` on overrides, `= default` / `= delete`, `enum class`, range-for, structured bindings, `auto` where the type is obvious, `constexpr` constants, `[[nodiscard]]` where a result must be used, `std::optional` instead of sentinel values.
4. **Rule of 0/5**: a class that manages a resource either owns it through RAII members (rule of 0) or defines all five special members correctly.

If clang-tidy is available and there is a `compile_commands.json`, `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" tidy <files>` can find candidates (`modernize-*` checks), but review every fix yourself.

Check the project's C++ standard (`CMAKE_CXX_STANDARD` / `cxx_std_*` in CMake, `CONFIG += c++17` in qmake) and only use features it allows. Ask before raising it.

End with a short list of what changed, per file.
