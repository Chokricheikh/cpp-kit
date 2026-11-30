---
description: Qt helper - review Qt code for common bugs, or migrate a qmake project to CMake
argument-hint: "[review | migrate]"
allowed-tools: Bash, Read, Edit, Write, Grep, Glob
---

Mode: $ARGUMENTS

If no mode was given, use `migrate` when the project only has a `.pro` file, and `review` otherwise.

## review
Review the Qt code (start with the files changed in `git status`, then the rest if the user asks) for real bugs:
- **Ownership**: QObjects with no parent that are never deleted; deleting a QObject that has a parent or is still in use (use `deleteLater()`).
- **Signals and slots**: old string-based `SIGNAL()` / `SLOT()` connections, where a typo fails silently at runtime (switch to the function-pointer syntax); lambdas that capture `this` or locals without a context object, which crash after the object dies (pass a context object as the third argument); missing queued connections across threads.
- **Threads**: touching widgets from a non-GUI thread; doing work in a `QThread` subclass constructor; moving an object that has a parent to another thread.
- **Strings**: user-facing strings not wrapped in `tr()`; `QString` built with `+` in loops (use `arg()` or `QStringBuilder`).
- **Models**: changing model data without `beginInsertRows` / `endInsertRows` (or the reset and remove equivalents).
- **Qt 5 leftovers in Qt 6**: `QRegExp`, `QTextCodec`, `qrand`, `QDesktopWidget`, `QStringRef`.

Report each problem with file:line and a one-line fix, fix the real bugs, then run `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" build`.

## migrate
Convert the qmake project to CMake:
1. Read every `.pro` / `.pri` file: `QT +=` modules, `SOURCES`, `HEADERS`, `FORMS`, `RESOURCES`, `CONFIG`, `DEFINES`, `INCLUDEPATH`, `LIBS`, `TEMPLATE` (app, lib, subdirs) and platform scopes such as `win32:` / `unix:`.
2. Write a `CMakeLists.txt` with modern Qt 6 CMake: `find_package(Qt6 REQUIRED COMPONENTS ...)`, `qt_standard_project_setup()`, `qt_add_executable` / `qt_add_library`, `target_link_libraries(... Qt6::Widgets ...)`, `qt_add_resources` for `.qrc` files, and `add_subdirectory` for `subdirs` projects. Keep the `.pro` file; do not delete it.
3. Build it with `bash "${CLAUDE_PLUGIN_ROOT}/scripts/cppkit.sh" build` (cpp-kit finds the Qt kit automatically) and fix it until it compiles and the tests pass.
4. Tell the user how to open it in Qt Creator (open `CMakeLists.txt`) and what, if anything, could not be translated.
