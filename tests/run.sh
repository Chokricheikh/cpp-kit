#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Chokricheikh
# cpp-kit - https://github.com/Chokricheikh/cpp-kit
#
# End-to-end tests for scripts/cppkit.sh on a real throwaway CMake project.
#   bash tests/run.sh            core tests (needs cmake + a C++ compiler)
#   CPPKIT_TEST_QT=1             also build a Qt project with qmake (needs Qt)
set -u
# Some steps sleep 1s before editing a source file: macOS ships make 3.81, which
# compares timestamps with 1-second resolution and would skip the rebuild.
KIT="$(cd "$(dirname "$0")/.." && pwd)/scripts/cppkit.sh"
T="$(mktemp -d)"; O="$(mktemp -d)"
trap 'rm -rf "$T" "$O"' EXIT
pass=0; fail=0; skip=0
ok()   { echo "ok   $1"; pass=$((pass+1)); }
bad()  { echo "FAIL $1"; fail=$((fail+1)); [ -f "$O/err" ] && sed 's/^/     | /' "$O/err" | tail -15; }
skp()  { echo "skip $1"; skip=$((skip+1)); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (want $3, got $2)"; fi; }
gate() { echo '{}' | CLAUDE_PROJECT_DIR="$T" bash "$KIT" gate >"$O/out" 2>"$O/err"; echo $?; }
snap() { echo '{}' | CLAUDE_PROJECT_DIR="$T" bash "$KIT" snapshot; }
kit()  { CLAUDE_PROJECT_DIR="$T" bash "$KIT" "$@"; }

cd "$T" && git init -q && git config core.autocrlf false && git config user.email t@t && git config user.name t
printf 'build*/\n' > .gitignore
cat > CMakeLists.txt <<'EOF'
cmake_minimum_required(VERSION 3.16)
project(demo CXX)
set(CMAKE_CXX_STANDARD 17)
add_library(calc calc.cpp)
add_executable(calc_test calc_test.cpp)
target_link_libraries(calc_test calc)
enable_testing()
add_test(NAME calc_test COMMAND calc_test)
EOF
printf 'int add(int a, int b);\n' > calc.h
printf '#include "calc.h"\nint add(int a, int b) { return a + b; }\n' > calc.cpp
printf '#include "calc.h"\nint main() { return add(2, 2) == 4 ? 0 : 1; }\n' > calc_test.cpp
git add -A && git commit -qm init

check "detect finds cmake" "$(kit detect | grep -c 'build system : cmake')" 1

snap
check "no changes -> allow stop, nothing built" "$(gate)" 0
[ ! -d build ] && ok "no changes -> no build dir created" || bad "no changes -> no build dir created"

echo '# notes' > README.md
check "non-C++ change -> allow stop" "$(gate)" 0

printf '#include "calc.h"\nint add(int a, int b) { return a + b }\n' > calc.cpp
check "syntax error -> block (exit 2)" "$(gate)" 2
grep -q 'does not compile' "$O/err" && ok "block says it does not compile" || bad "block says it does not compile"
grep -q 'calc.cpp' "$O/err" && ok "error summary points to calc.cpp" || bad "error summary points to calc.cpp"

sleep 1; printf '#include "calc.h"\nint add(int a, int b) { return a - b; }\n' > calc.cpp
check "compiles but test fails -> block" "$(gate)" 2
grep -q 'tests fail' "$O/err" && ok "block says tests fail" || bad "block says tests fail"

sleep 1; printf '#include "calc.h"\nint add(int a, int b) { return b + a; }\n' > calc.cpp
check "fixed -> allow stop" "$(gate)" 0
grep -q 'build OK, tests pass' "$O/out" && ok "success message" || bad "success message: $(cat "$O/out")"
check "no new change -> allow without rebuilding" "$(gate)" 0

check "build command exit 0" "$(kit build >/dev/null 2>&1; echo $?)" 0
check "test command exit 0" "$(kit test >"$O/out" 2>&1; echo $?)" 0
grep -q '✓ tests pass' "$O/out" && ok "test command reports pass" || bad "test command reports pass"

snap
printf 'int broken(\n' > extra.cpp; printf 'add_library(extra extra.cpp)\n' >> CMakeLists.txt
for i in 1 2 3; do gate >/dev/null; done
check "after max attempts -> let go" "$(gate)" 0
grep -q 'after 3 attempts' "$O/out" && ok "give-up message" || bad "give-up message"
git checkout -q CMakeLists.txt && rm extra.cpp

mkdir -p .claude && touch .claude/cpp-kit.off; snap; echo 'int x;' >> calc.cpp
check "paused -> allow" "$(gate)" 0
rm -rf .claude; git checkout -q calc.cpp

# format hook
CF="$(CLAUDE_PROJECT_DIR="$T" bash -c 'source <(sed -n "/^has()/p;/^vs_path()/,/^}/p;/^find_llvm_tool()/,/^}/p" "$0"); IS_WIN=0; case "$(uname -s)" in MINGW*|MSYS*) IS_WIN=1;; esac; find_llvm_tool clang-format CLANG_FORMAT' "$KIT" 2>/dev/null)"
if [ -n "$CF" ]; then
  printf 'int   ugly (  int a){return a;}\n' > ugly.cpp
  hook_json="{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"$T/ugly.cpp\"}}"
  echo "$hook_json" | CLAUDE_PROJECT_DIR="$T" bash "$KIT" format-hook
  check "no .clang-format -> file untouched" "$(cat ugly.cpp)" 'int   ugly (  int a){return a;}'
  printf 'BasedOnStyle: LLVM\n' > .clang-format
  echo "$hook_json" | CLAUDE_PROJECT_DIR="$T" bash "$KIT" format-hook
  check "with .clang-format -> file formatted" "$(head -1 ugly.cpp)" 'int ugly(int a) { return a; }'
  rm ugly.cpp .clang-format
else
  skp "format hook (clang-format not found)"
fi

# sanitizers: a deliberate heap buffer overflow must be caught
printf '#include "calc.h"\nint main() { int* p = new int[2]; p[2] = add(1, 1); int r = p[2]; delete[] p; return r == 2 ? 0 : 1; }\n' > calc_test.cpp
kit sanitize >"$O/out" 2>&1; rc=$?
if grep -q 'need Visual Studio\|supports CMake' "$O/out"; then
  skp "sanitize (no sanitizer-capable compiler here)"
else
  check "sanitize catches heap overflow (exit 1)" "$rc" 1
  grep -Eqi 'heap-buffer-overflow|runtime error|UndefinedBehaviorSanitizer' "$O/out" && ok "report names the memory bug (ASan or UBSan)" || { cp "$O/out" "$O/err"; bad "report names the memory bug"; }
fi
git checkout -q calc_test.cpp

# qmake / Qt (opt-in: slow, needs Qt)
if [ "${CPPKIT_TEST_QT:-0}" = 1 ]; then
  Q="$(mktemp -d)"
  ( cd "$Q" && git init -q && git config user.email t@t && git config user.name t
    printf 'QT += core\nCONFIG += console c++17\nCONFIG -= app_bundle\nSOURCES += main.cpp\n' > app.pro
    printf '#include <QString>\n#include <cstdio>\nint main() { QString s = QStringLiteral("ok"); std::puts(qPrintable(s)); return 0; }\n' > main.cpp
    git add -A && git commit -qm init )
  check "qmake detected" "$(CLAUDE_PROJECT_DIR="$Q" bash "$KIT" detect | grep -c 'build system : qmake')" 1
  CLAUDE_PROJECT_DIR="$Q" bash "$KIT" build >"$O/err" 2>&1; check "Qt qmake project builds" "$?" 0
  rm -rf "$Q"
fi

echo; echo "$pass passed, $fail failed, $skip skipped"; [ "$fail" = 0 ]
