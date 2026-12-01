<div align="center">

# cpp-kit

[![test](https://github.com/Chokricheikh/cpp-kit/actions/workflows/test.yml/badge.svg)](https://github.com/Chokricheikh/cpp-kit/actions)

**The C++ toolkit for Claude Code.**

Claude can't say "done" until your code compiles and your tests pass. On top of that you get sanitizers, crash triage, a CMake doctor, a modernizer, a compiler-error decoder and Qt support.

CMake · qmake / Qt · MSVC · GCC · Clang · Meson · Make · Windows · Linux · macOS

</div>

---

## Why

Claude Code is great at C++, until it says:

> "I've refactored the parser, everything should work now!"

…and the project doesn't even compile. Or it compiles, and a test segfaults. C++ punishes "should work". cpp-kit makes Claude prove it.

## Install

```
/plugin marketplace add Chokricheikh/cpp-kit
/plugin install cpp-kit@cpp-kit
```

No config. cpp-kit finds your build system, your existing build directory (Qt Creator, CLion, Visual Studio, presets), your Qt kit and your clang tools.

## What happens

**1. The compile gate.** When Claude finishes a task that touched C/C++ or build files, cpp-kit builds the project and runs the tests. If anything fails, Claude is sent back to work with only the errors that matter:

```
● Stop hook: cpp-kit: you are not done. The project does not compile (attempt 1/3).
  Fix the real cause. Do not comment out code, add casts or #pragma warning(disable),
  weaken or delete tests, or change compiler flags just to get green.

  First errors:
  main.cpp(2,87): error C2280: 'std::unique_ptr<int>::unique_ptr(const std::unique_ptr<int> &)':
  attempting to reference a deleted function

● You're copying a unique_ptr, which can only be moved. Fixing with std::move…

● cpp-kit ✓ build OK, tests pass
```

- Questions and read-only turns cost nothing: no build runs unless C/C++ or build files changed.
- After 3 failed attempts it lets go and tells you, so it never loops forever.

**2. Auto-format.** If your project has a `.clang-format`, every file Claude edits is formatted right after the edit. Projects without one are never touched.

## Commands

| Command | What it does |
|---|---|
| `/cpp-kit:build [test]` | Build (and test), then fix every error |
| `/cpp-kit:explain-error` | Turns a 300-line template error into one plain sentence plus the fix |
| `/cpp-kit:sanitize` | Builds with **AddressSanitizer + UBSan** (or MSVC ASan), runs your tests and fixes every memory bug and UB it finds |
| `/cpp-kit:crash` | Paste a stack trace or crash log; it finds the faulty line and fixes the cause |
| `/cpp-kit:cmake-doctor` | Fixes configure errors and missing packages, and moves old CMake to modern target-based CMake |
| `/cpp-kit:modernize` | Upgrades legacy C++ to C++17/20 (RAII, smart pointers, `std::span`…) in small steps, testing after each one |
| `/cpp-kit:qt review` | Finds Qt bugs: ownership leaks, dangling lambda connections, cross-thread widget access, model signal misuse, Qt 5 leftovers |
| `/cpp-kit:qt migrate` | Converts a qmake `.pro` project to modern Qt 6 CMake, and builds it |
| `/cpp-kit:pause off` | Turn the gate off for this project (`on` to re-enable) |

## Agents

| Agent | Role |
|---|---|
| `ub-hunter` | Hunts undefined behavior: dangling references, iterator invalidation, signed overflow, aliasing, data races, missing virtual destructors… |
| `cpp-reviewer` | Senior modern-C++ review: ownership, exception safety, API design, performance that matters |

Ask Claude: *"use ub-hunter on my changes"*.

## Supported setups

| Build system | Build | Tests |
|---|---|---|
| CMake (any generator, presets, existing build dirs) | `cmake --build` | `ctest` |
| qmake / Qt (MinGW or MSVC kits, found automatically) | `qmake` + `make` / `mingw32-make` / `nmake` / `jom` | `make check` |
| Visual Studio `.sln` / `.vcxproj` | MSBuild (found via vswhere) | — |
| Meson | `meson compile` | `meson test` |
| Make | `make` | `make check` / `make test` |

| Sanitizers | |
|---|---|
| Linux / macOS (GCC, Clang) | AddressSanitizer + UndefinedBehaviorSanitizer (+ LeakSanitizer on Linux) |
| Windows (MSVC) | AddressSanitizer |

## Configuration

Optional `.cppkit` file at your project root:

```ini
# custom commands, if auto-detection isn't what you want
build=cmake --build out/build/x64-Debug
test=ctest --test-dir out/build/x64-Debug -L fast
build_dir=out/build/x64-Debug
```

| Env var | Default | |
|---|---|---|
| `CPPKIT_GATE_TESTS` | `1` | `0` = the gate only checks that it compiles |
| `CPPKIT_TIMEOUT` | `900` | Seconds per build or test run |
| `CPPKIT_MAX_ATTEMPTS` | `3` | Blocked stops per prompt before giving up |
| `CPPKIT_FORMAT` | `1` | `0` = no auto-format after edits |
| `CPPKIT_DISABLE` | `0` | `1` = gate off everywhere |
| `QMAKE`, `QT_ROOT`, `CLANG_FORMAT`, `CLANG_TIDY` | auto | Point to specific tools |

You can also run the script yourself: `bash scripts/cppkit.sh detect | build | test | sanitize | format | tidy`.

## FAQ

**My full build takes 10 minutes.** Set `CPPKIT_GATE_TESTS=0` and point `build=` in `.cppkit` at the target you're working on. Incremental builds are usually fast.

**Windows?** Yes, it's tested there first, with MSVC, MinGW, Qt 6 and Git Bash (which Claude Code uses for hooks).

**Dependencies?** Only bash and git, plus your normal C++ toolchain.

## Also see

- [done-gate](https://github.com/Chokricheikh/done-gate): the same "prove it's done" gate for JS/TS, Python, Rust, Go, PHP, Ruby, Flutter, Java and .NET.
- [perf-gate](https://github.com/Chokricheikh/perf-gate): blocks Claude when it makes your code slower, by benchmarking against the last commit (Google Benchmark, criterion, Go, pytest-benchmark, BenchmarkDotNet, vitest).
- [token-doctor](https://github.com/Chokricheikh/token-doctor): find out where your Claude Code tokens go, by cause, and stop the waste (read guard, squeezed build/test output). 100% local.
- [ai-cpp-kit](https://github.com/Chokricheikh/ai-cpp-kit): put a local LLM in your C++ app (tested llama.cpp engine, Qt/QML chat window, "AI really works" gate).
- [llmtap](https://github.com/Chokricheikh/llmtap): native desktop app that shows, live, every request your AI agents send to the model (prompts, tools, tokens, cost).

## Contributing

PRs are welcome, especially for more build systems (Bazel, Buck2, xmake, build2) and test frameworks. Run the tests with:

```bash
bash tests/run.sh
CPPKIT_TEST_QT=1 bash tests/run.sh   # also builds a Qt project
```

## License

MIT
