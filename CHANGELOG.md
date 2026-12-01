# Changelog

All notable changes to cpp-kit are documented here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- License and author headers in every script.
- Links to the sibling projects in the README.

## [0.1.0] - 2026-11-30

First release.

### Added
- Stop-hook compile gate: builds and runs the tests after C/C++ or build-file changes, and blocks with a short error summary.
- Build system detection: CMake (reusing existing build dirs from Qt Creator, CLion or Visual Studio), qmake/Qt (MinGW and MSVC kits), MSBuild, Meson and Make. Qt is found automatically for CMake projects.
- clang-format on edited files when the project has a `.clang-format`.
- Sanitizers: ASan + UBSan with GCC/Clang, and ASan with MSVC.
- Commands `build`, `explain-error`, `sanitize`, `crash`, `cmake-doctor`, `modernize`, `qt` and `pause`; agents `ub-hunter` and `cpp-reviewer`.
- End-to-end tests on a real CMake project, and CI on Linux, macOS and Windows.

### Fixed
- MSVC flags are passed in dash form (`-fsanitize=address`), because Git Bash rewrote `/flag` arguments into Windows paths.
- Compatible with bash 3.2 on macOS (empty arrays under `set -u`).

[Unreleased]: https://github.com/Chokricheikh/cpp-kit/compare/main...HEAD
[0.1.0]: https://github.com/Chokricheikh/cpp-kit/commits/main
