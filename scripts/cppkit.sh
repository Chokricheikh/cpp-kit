#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Chokricheikh
# cpp-kit - https://github.com/Chokricheikh/cpp-kit
#
# cpp-kit: the C++ toolkit for Claude Code.
#
# Usage: cppkit.sh <command> [args]
#   detect            show what cpp-kit found (build system, build dir, Qt, clang tools)
#   build             configure if needed and build; prints a short error summary on failure
#   test              build, then run the tests (ctest, meson test, make test)
#   format [--check] [files]   clang-format changed files (only if the project has a .clang-format)
#   tidy [files]      clang-tidy changed source files (needs compile_commands.json)
#   sanitize          CMake only: build with AddressSanitizer + UBSan in build-sanitize/ and run the tests
#   snapshot | gate | format-hook   used by the plugin hooks
#
# Config: a .cppkit file at the project root (key=value), or environment variables:
#   build=<cmd>   test=<cmd>   build_dir=<dir>          (CPPKIT_BUILD, CPPKIT_TEST, CPPKIT_BUILD_DIR)
#   CPPKIT_GATE_TESTS=0   only compile in the Stop gate, skip tests
#   CPPKIT_TIMEOUT=900    seconds for a build or test run
#   CPPKIT_MAX_ATTEMPTS=3 blocked stops per prompt before letting go
#   CPPKIT_FORMAT=0       do not auto-format files after Claude edits them
#   CPPKIT_DISABLE=1      turn the gate off (or create .claude/cpp-kit.off)
#   QMAKE, QT_ROOT, CLANG_FORMAT, CLANG_TIDY   override tool discovery

set -u

SELF="${BASH_SOURCE[0]}"
CMD="${1:-help}"
[ $# -gt 0 ] && shift

cd "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null || exit 0

TIMEOUT="${CPPKIT_TIMEOUT:-900}"
MAX_ATTEMPTS="${CPPKIT_MAX_ATTEMPTS:-3}"
BUILD_DIR="${CPPKIT_BUILD_DIR:-}"
CPPKIT_BUILD="${CPPKIT_BUILD:-}"
CPPKIT_TEST="${CPPKIT_TEST:-}"

if [ -f .cppkit ]; then
  while IFS='=' read -r k v; do
    v="${v%$'\r'}"
    case "$k" in
      build) CPPKIT_BUILD="$v" ;;
      test) CPPKIT_TEST="$v" ;;
      build_dir) BUILD_DIR="$v" ;;
    esac
  done < <(grep -v '^[[:space:]]*#' .cppkit)
fi

IS_WIN=0
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;; esac

CPP_RE='\.(c|cc|cpp|cxx|c\+\+|h|hh|hpp|hxx|ipp|tpp|inl|cu|m|mm)$'
SRC_RE='\.(c|cc|cpp|cxx|c\+\+|cu|m|mm)$'
BUILD_RE='(CMakeLists\.txt|\.cmake|CMakePresets\.json|\.pro|\.pri|meson\.build|Makefile|makefile|\.vcxproj|\.sln|\.slnx|\.ui|\.qrc|\.qml)$'

has() { command -v "$1" >/dev/null 2>&1; }
jobs_n() { nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4; }

json_escape() {
  printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' -e 's/\r//g' | awk 'BEGIN{ORS="\\n"} {print}' | sed 's/\\n$//'
}
system_message() { printf '{"systemMessage":"%s"}\n' "$(json_escape "$1")"; }

# ---------------------------------------------------------------------------
# Tool discovery
# ---------------------------------------------------------------------------

vs_path() {
  [ "$IS_WIN" = 1 ] || return 1
  local vw="/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe" p
  [ -x "$vw" ] || return 1
  p="$("$vw" -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>/dev/null | tr -d '\r' | head -1)"
  [ -n "$p" ] || return 1
  cygpath -u "$p"
}

find_llvm_tool() {
  # $1 = tool name, $2 = env var that overrides it
  local n="$1" override="${!2:-}" p vs
  if [ -n "$override" ]; then echo "$override"; return 0; fi
  if has "$n"; then command -v "$n"; return 0; fi
  for p in /opt/homebrew/opt/llvm/bin /usr/local/opt/llvm/bin "/c/Program Files/LLVM/bin"; do
    [ -x "$p/$n" ] && { echo "$p/$n"; return 0; }
    [ -x "$p/$n.exe" ] && { echo "$p/$n.exe"; return 0; }
  done
  if vs="$(vs_path)" && [ -x "$vs/VC/Tools/Llvm/x64/bin/$n.exe" ]; then
    echo "$vs/VC/Tools/Llvm/x64/bin/$n.exe"; return 0
  fi
  return 1
}

load_msvc_env() {
  # Import the vcvars64 environment into this shell (needed by nmake/jom/qmake with an MSVC kit).
  [ "$IS_WIN" = 1 ] || return 0
  [ -n "${INCLUDE:-}" ] && return 0
  local vs bat dump line
  vs="$(vs_path)" || return 1
  bat="$(mktemp -t cppkitXXXX).bat"
  printf '@call "%s" >nul\r\n@set\r\n' "$(cygpath -w "$vs/VC/Auxiliary/Build/vcvars64.bat")" >"$bat"
  dump="$(cmd //c "$(cygpath -w "$bat")" 2>/dev/null | tr -d '\r')"
  rm -f "$bat"
  while IFS= read -r line; do
    case "$line" in
      INCLUDE=*) export INCLUDE="${line#*=}" ;;
      LIB=*) export LIB="${line#*=}" ;;
      LIBPATH=*) export LIBPATH="${line#*=}" ;;
      Path=*|PATH=*) export PATH="$(cygpath -u -p "${line#*=}"):$PATH" ;;
    esac
  done <<<"$dump"
  [ -n "${INCLUDE:-}" ]
}

qt_kits() {
  # Print Qt kit directories, newest version first, desktop kits only.
  local root v k
  for root in "${QT_ROOT:-}" /c/Qt "$HOME/Qt" /opt/Qt; do
    [ -n "$root" ] && [ -d "$root" ] || continue
    for v in $(ls -d "$root"/[0-9]* 2>/dev/null | sort -rV); do
      for k in "$v"/mingw* "$v"/msvc* "$v"/gcc_64 "$v"/linux_gcc_64 "$v"/macos "$v"/clang_64; do
        [ -x "$k/bin/qmake" ] || [ -x "$k/bin/qmake.exe" ] && echo "$k"
      done
    done
  done
}

find_qmake() {
  local q k
  if [ -n "${QMAKE:-}" ]; then echo "$QMAKE"; return 0; fi
  for q in qmake6 qmake; do has "$q" && { command -v "$q"; return 0; }; done
  k="$(qt_kits | head -1)"
  [ -n "$k" ] && { echo "$k/bin/qmake"; return 0; }
  return 1
}

add_qt_mingw_to_path() {
  # $1 = kit dir. Qt's MinGW kits need the matching compiler from <QtRoot>/Tools.
  local tools
  tools="$(ls -d "$1"/../../Tools/mingw*_64/bin 2>/dev/null | sort -rV | head -1)"
  [ -n "$tools" ] && export PATH="$tools:$PATH"
}

make_tool() { local m; for m in make mingw32-make gmake; do has "$m" && { echo "$m"; return 0; }; done; return 1; }

# ---------------------------------------------------------------------------
# Project detection
# ---------------------------------------------------------------------------

in_git() { git rev-parse --is-inside-work-tree >/dev/null 2>&1; }

build_system() {
  if [ -n "$CPPKIT_BUILD" ]; then echo custom; return; fi
  if [ -f CMakeLists.txt ]; then echo cmake; return; fi
  if ls ./*.pro >/dev/null 2>&1; then echo qmake; return; fi
  if [ -f meson.build ]; then echo meson; return; fi
  if ls ./*.sln ./*.slnx ./*.vcxproj >/dev/null 2>&1; then echo msbuild; return; fi
  if [ -f Makefile ] || [ -f makefile ] || [ -f GNUmakefile ]; then echo make; return; fi
  echo none
}

cmake_build_dir() {
  # Reuse the developer's own configured build (Qt Creator, CLion, VS, presets) when there is one.
  if [ -n "$BUILD_DIR" ]; then echo "$BUILD_DIR"; return; fi
  local c
  c="$(find . -maxdepth 4 -name CMakeCache.txt -not -path './.git/*' -not -path './build-sanitize/*' -newer CMakeLists.txt 2>/dev/null | head -1)"
  [ -z "$c" ] && c="$(find . -maxdepth 4 -name CMakeCache.txt -not -path './.git/*' -not -path './build-sanitize/*' 2>/dev/null | head -1)"
  if [ -n "$c" ]; then dirname "$c" | sed 's|^\./||'; else echo build; fi
}

uses_qt() { grep -Eqs 'find_package\(\s*Qt[56]?' CMakeLists.txt; }

qt_kit_for_cmake() {
  # With Visual Studio on Windows, CMake's default generator needs an MSVC Qt kit.
  local kit=""
  if [ "$IS_WIN" = 1 ] && vs_path >/dev/null; then kit="$(qt_kits | grep -m1 '/msvc')"; fi
  [ -z "$kit" ] && kit="$(qt_kits | head -1)"
  [ -n "$kit" ] && echo "$kit"
}

cmake_configure_args() {
  # Extra args for a fresh configure: find Qt automatically if the project needs it.
  uses_qt || return 0
  [ -n "${CMAKE_PREFIX_PATH:-}" ] && return 0
  local kit
  kit="$(qt_kit_for_cmake)" || return 0
  echo "-DCMAKE_PREFIX_PATH=$kit"
  case "$kit" in */mingw*) echo "-G"; echo "MinGW Makefiles" ;; esac
}

apply_args_env() {
  # cmake_configure_args runs in a subshell; put a Qt MinGW compiler on PATH here if it chose one.
  local a
  for a in "$@"; do
    case "$a" in -DCMAKE_PREFIX_PATH=*/mingw*) add_qt_mingw_to_path "${a#-DCMAKE_PREFIX_PATH=}" ;; esac
  done
}

cached_mingw_env() {
  # A MinGW build dir configured earlier still needs Qt's compiler on PATH.
  local dir="$1" p
  grep -q 'CMAKE_GENERATOR:INTERNAL=MinGW' "$dir/CMakeCache.txt" 2>/dev/null || return 0
  p="$(grep -Eo '^CMAKE_PREFIX_PATH:[A-Z]*=.*' "$dir/CMakeCache.txt" | sed 's/^[^=]*=//')"
  case "$p" in */mingw*) add_qt_mingw_to_path "$p" ;; esac
}

qt_runtime_path() {
  # Make Qt DLLs findable when tests run on Windows.
  local p kit
  p="$(grep -Eo 'Qt6_DIR:PATH=.*|Qt5_DIR:PATH=.*' "$1/CMakeCache.txt" 2>/dev/null | head -1 | sed 's/.*=//')"
  [ -n "$p" ] && kit="$(cd "$p/../../.." 2>/dev/null && pwd)" && [ -d "$kit/bin" ] && export PATH="$kit/bin:$PATH"
  return 0
}

changed_files() {
  { git diff HEAD --name-only 2>/dev/null || git diff --name-only; git ls-files --others --exclude-standard; } 2>/dev/null |
    sort -u | while IFS= read -r f; do [ -f "$f" ] && echo "$f" 2>/dev/null; done
}

# ---------------------------------------------------------------------------
# Build and test (raw output; callers summarize)
# ---------------------------------------------------------------------------

do_build() {
  case "$(build_system)" in
    custom) bash -c "$CPPKIT_BUILD" ;;
    cmake)
      local dir args=()
      dir="$(cmake_build_dir)"
      if [ ! -f "$dir/CMakeCache.txt" ]; then
        while IFS= read -r a; do args+=("$a"); done < <(cmake_configure_args)
        apply_args_env ${args[@]+"${args[@]}"}
        echo "+ cmake -S . -B $dir ${args[*]:-}"
        cmake -S . -B "$dir" -DCMAKE_BUILD_TYPE=Debug -DCMAKE_EXPORT_COMPILE_COMMANDS=ON ${args[@]+"${args[@]}"} || return $?
      else
        cached_mingw_env "$dir"
      fi
      echo "+ cmake --build $dir"
      cmake --build "$dir" --parallel "$(jobs_n)" --config Debug
      ;;
    qmake)
      local q pro kit spec mk
      q="$(find_qmake)" || { echo "qmake not found. Set QMAKE=/path/to/qmake or add it to PATH."; return 127; }
      pro="$(ls ./*.pro | head -1)"
      kit="$(dirname "$(dirname "$q")")"
      export PATH="$kit/bin:$PATH"
      spec="$("$q" -query QMAKE_XSPEC 2>/dev/null | tr -d '\r')"
      case "$spec" in
        *msvc*) load_msvc_env || { echo "MSVC Qt kit found but Visual Studio C++ tools are missing."; return 127; }
                if has jom; then mk="jom -j$(jobs_n)"; else mk="nmake -nologo"; fi ;;
        *mingw*|win32-g++*) add_qt_mingw_to_path "$kit"; mk="mingw32-make -j$(jobs_n)" ;;
        *) mk="$(make_tool) -j$(jobs_n)" ;;
      esac
      local dir="${BUILD_DIR:-build}"
      mkdir -p "$dir"
      echo "+ qmake $pro ($spec) && $mk"
      (cd "$dir" && "$q" "../$pro" CONFIG+=debug && $mk)
      ;;
    meson)
      [ -d "${BUILD_DIR:-builddir}" ] || meson setup "${BUILD_DIR:-builddir}" || return $?
      meson compile -C "${BUILD_DIR:-builddir}"
      ;;
    msbuild)
      local msb sln vs
      sln="$(ls ./*.sln ./*.slnx ./*.vcxproj 2>/dev/null | head -1)"
      if has msbuild; then msb=msbuild
      elif vs="$(vs_path)" && [ -x "$vs/MSBuild/Current/Bin/amd64/MSBuild.exe" ]; then msb="$vs/MSBuild/Current/Bin/amd64/MSBuild.exe"
      else echo "MSBuild not found."; return 127; fi
      "$msb" "$sln" -m -nologo -v:minimal -p:Configuration=Debug
      ;;
    make)
      local mk; mk="$(make_tool)" || { echo "make not found."; return 127; }
      $mk -j"$(jobs_n)"
      ;;
    *) echo "No C/C++ build system found (CMake, qmake, Meson, MSBuild, Make). Add build=<command> to a .cppkit file."; return 200 ;;
  esac
}

do_test() {
  # Exit 200 means "no tests to run".
  if [ -n "$CPPKIT_TEST" ]; then bash -c "$CPPKIT_TEST"; return; fi
  case "$(build_system)" in
    cmake)
      local dir n; dir="$(cmake_build_dir)"
      qt_runtime_path "$dir"
      n="$(ctest --test-dir "$dir" -N -C Debug 2>/dev/null | grep -Eo 'Total Tests: [0-9]+' | grep -Eo '[0-9]+')"
      [ "${n:-0}" = 0 ] && return 200
      ctest --test-dir "$dir" -C Debug --output-on-failure --timeout 300
      ;;
    meson) meson test -C "${BUILD_DIR:-builddir}" --print-errorlogs ;;
    make|qmake)
      local mk dir="."; mk="$(make_tool)" || return 200
      [ "$(build_system)" = qmake ] && dir="${BUILD_DIR:-build}"
      grep -Eq '^check:' "$dir/Makefile" 2>/dev/null && { (cd "$dir" && $mk check); return; }
      grep -Eq '^test:' "$dir/Makefile" 2>/dev/null && { (cd "$dir" && $mk test); return; }
      return 200
      ;;
    *) return 200 ;;
  esac
}

summarize() {
  local errs
  errs="$(grep -E '(error|Error|ERROR|fatal|undefined reference|unresolved external|LNK[0-9]{4}|FAILED|Failed|AddressSanitizer|LeakSanitizer|runtime error:|Assertion|Segmentation fault)' "$1" | grep -v '^+ ' | awk '!seen[$0]++' | head -n "${CPPKIT_ERRORS:-30}")"
  if [ -n "$errs" ]; then printf 'First errors:\n%s\n\n' "$errs"; fi
  printf 'Last lines:\n'; tail -n "${CPPKIT_TAIL:-25}" "$1"
}

run_timed() {
  # Run one of this script's internal steps in a subprocess, with a timeout.
  if has timeout; then CPPKIT_INTERNAL=1 timeout "$TIMEOUT" bash "$SELF" "$@"
  else CPPKIT_INTERNAL=1 bash "$SELF" "$@"; fi
}

LOG="${TMPDIR:-/tmp}/cppkit-last.log"

# ---------------------------------------------------------------------------
# Formatting and linting
# ---------------------------------------------------------------------------

has_format_config() {
  # Walk up from $1 to the project root looking for .clang-format / _clang-format.
  local d root
  d="$(cd "$1" 2>/dev/null && pwd)" || return 1
  root="$(pwd)"
  while :; do
    [ -f "$d/.clang-format" ] || [ -f "$d/_clang-format" ] && return 0
    [ "$d" = "$root" ] || [ "$d" = "/" ] || [ -z "$d" ] && return 1
    d="$(dirname "$d")"
  done
}

cmd_format() {
  local check=0 cf files=() f bad=0
  [ "${1:-}" = "--check" ] && { check=1; shift; }
  cf="$(find_llvm_tool clang-format CLANG_FORMAT)" || { echo "clang-format not found."; return 0; }
  if [ $# -gt 0 ]; then files=("$@"); else while IFS= read -r f; do files+=("$f"); done < <(changed_files | grep -Ei "$CPP_RE"); fi
  [ ${#files[@]} -eq 0 ] && { echo "No changed C/C++ files."; return 0; }
  for f in "${files[@]}"; do
    has_format_config "$(dirname "$f")" || continue
    if [ "$check" = 1 ]; then
      "$cf" --dry-run --Werror "$f" >/dev/null 2>&1 || { echo "needs formatting: $f"; bad=1; }
    else
      "$cf" -i "$f" && echo "formatted: $f"
    fi
  done
  return $bad
}

cmd_tidy() {
  local ct dir files=() f
  ct="$(find_llvm_tool clang-tidy CLANG_TIDY)" || { echo "clang-tidy not found."; return 0; }
  dir="$(cmake_build_dir)"
  [ -f "$dir/compile_commands.json" ] || [ -f compile_commands.json ] && [ ! -f "$dir/compile_commands.json" ] && dir="."
  if [ ! -f "$dir/compile_commands.json" ]; then
    echo "No compile_commands.json. With CMake, configure with -DCMAKE_EXPORT_COMPILE_COMMANDS=ON and a Ninja or Makefile generator."
    return 0
  fi
  if [ $# -gt 0 ]; then files=("$@"); else while IFS= read -r f; do files+=("$f"); done < <(changed_files | grep -Ei "$SRC_RE"); fi
  [ ${#files[@]} -eq 0 ] && { echo "No changed C/C++ source files."; return 0; }
  "$ct" -p "$dir" --quiet "${files[@]}"
}

# ---------------------------------------------------------------------------
# Sanitizers
# ---------------------------------------------------------------------------

cmd_sanitize() {
  [ "$(build_system)" = cmake ] || { echo "sanitize supports CMake projects. For others, add -fsanitize=address,undefined (GCC/Clang) or /fsanitize=address (MSVC) to your build flags."; return 2; }
  local dir=build-sanitize args=() a
  if [ "$IS_WIN" = 1 ]; then
    vs_path >/dev/null || { echo "On Windows, sanitizers need Visual Studio's MSVC (MinGW GCC has no AddressSanitizer)."; return 2; }
    # Dash-style MSVC flags: Git Bash rewrites "/flag" arguments into Windows paths.
    args=(-DCMAKE_CXX_FLAGS="-fsanitize=address -Zi -EHsc" -DCMAKE_C_FLAGS="-fsanitize=address -Zi"
          -DCMAKE_CXX_FLAGS_DEBUG="-Od -Ob0" -DCMAKE_C_FLAGS_DEBUG="-Od -Ob0"
          -DCMAKE_EXE_LINKER_FLAGS="-INCREMENTAL:NO -DEBUG" -DCMAKE_SHARED_LINKER_FLAGS="-INCREMENTAL:NO -DEBUG")
    echo "Using MSVC AddressSanitizer (MSVC has no UBSan)."
  else
    local f="-fsanitize=address,undefined -fno-omit-frame-pointer -fno-sanitize-recover=undefined -g -O1"
    args=(-DCMAKE_CXX_FLAGS="$f" -DCMAKE_C_FLAGS="$f" -DCMAKE_EXE_LINKER_FLAGS="-fsanitize=address,undefined" -DCMAKE_SHARED_LINKER_FLAGS="-fsanitize=address,undefined")
    echo "Using AddressSanitizer + UndefinedBehaviorSanitizer."
  fi
  while IFS= read -r a; do args+=("$a"); done < <(cmake_configure_args)
  apply_args_env ${args[@]+"${args[@]}"}
  if [ "$IS_WIN" = 1 ]; then
    # MSVC's ASan runtime DLL lives next to cl.exe; tests need it on PATH.
    local asan_dir
    asan_dir="$(ls -d "$(vs_path)"/VC/Tools/MSVC/*/bin/Hostx64/x64 2>/dev/null | sort -rV | head -1)"
    [ -n "$asan_dir" ] && export PATH="$asan_dir:$PATH"
  fi
  if [ ! -f "$dir/CMakeCache.txt" ]; then
    cmake -S . -B "$dir" -DCMAKE_BUILD_TYPE=Debug -DCMAKE_EXPORT_COMPILE_COMMANDS=ON ${args[@]+"${args[@]}"} >"$LOG" 2>&1 || { echo "✗ configure failed"; summarize "$LOG"; return 1; }
  fi
  cmake --build "$dir" --parallel "$(jobs_n)" --config Debug >"$LOG" 2>&1 || { echo "✗ sanitizer build failed"; summarize "$LOG"; return 1; }
  echo "✓ built with sanitizers in $dir/"
  qt_runtime_path "$dir"
  local n
  n="$(ctest --test-dir "$dir" -N -C Debug 2>/dev/null | grep -Eo 'Total Tests: [0-9]+' | grep -Eo '[0-9]+')"
  if [ "${n:-0}" = 0 ]; then
    echo "No ctest tests registered. Run your program from $dir/ to exercise it; sanitizer reports print to stderr."
    return 0
  fi
  case "$(uname -s)" in Linux*) export ASAN_OPTIONS="${ASAN_OPTIONS:-detect_leaks=1:abort_on_error=1}" ;; esac
  export UBSAN_OPTIONS="${UBSAN_OPTIONS:-print_stacktrace=1:halt_on_error=1}"
  if ctest --test-dir "$dir" -C Debug --output-on-failure --timeout 600 >"$LOG" 2>&1; then
    echo "✓ $n test(s) clean under sanitizers"
  else
    echo "✗ sanitizer or test failures"
    grep -nE 'ERROR: (AddressSanitizer|LeakSanitizer)|runtime error:|SUMMARY:' "$LOG" | head -n 20
    echo; tail -n 60 "$LOG"; echo; echo "Full log: $LOG"
    return 1
  fi
}

# ---------------------------------------------------------------------------
# Hooks
# ---------------------------------------------------------------------------

state_dir() { local d; d="$(git rev-parse --absolute-git-dir 2>/dev/null)/cpp-kit"; mkdir -p "$d"; echo "$d"; }

fingerprint() {
  {
    git diff HEAD 2>/dev/null || { git diff; git diff --cached; }
    git ls-files --others --exclude-standard 2>/dev/null | head -n 2000 | while IFS= read -r f; do
      printf '%s ' "$f"; git hash-object -- "$f" 2>/dev/null || echo
    done
  } | git hash-object --stdin
}

cmd_format_hook() {
  local json f cf
  json="$(cat)"
  [ "${CPPKIT_FORMAT:-1}" = 0 ] && return 0
  f="$(printf '%s' "$json" | grep -o '"file_path"[[:space:]]*:[[:space:]]*"[^"]*"' | head -1 | sed -e 's/^.*:[[:space:]]*"//' -e 's/"$//' -e 's/\\\\/\\/g')"
  [ -n "$f" ] || return 0
  [ "$IS_WIN" = 1 ] && has cygpath && f="$(cygpath -u "$f")"
  printf '%s' "$f" | grep -Eiq "$CPP_RE" || return 0
  [ -f "$f" ] && has_format_config "$(dirname "$f")" || return 0
  cf="$(find_llvm_tool clang-format CLANG_FORMAT)" || return 0
  "$cf" -i "$f" >/dev/null 2>&1
  return 0
}

cmd_gate() {
  cat >/dev/null 2>&1
  [ "${CPPKIT_DISABLE:-0}" = 1 ] && return 0
  [ -f .claude/cpp-kit.off ] && return 0
  in_git || return 0
  [ "$(build_system)" = none ] && return 0
  local sd now attempts rc tests_msg=""
  sd="$(state_dir)"
  now="$(fingerprint)"
  if [ -f "$sd/baseline" ]; then
    [ "$now" = "$(cat "$sd/baseline")" ] && return 0
  fi
  changed_files | grep -Eiq "$CPP_RE|$BUILD_RE" || return 0

  attempts="$(cat "$sd/attempts" 2>/dev/null || echo 0)"
  case "$attempts" in ''|*[!0-9]*) attempts=0 ;; esac
  if [ "$attempts" -ge "$MAX_ATTEMPTS" ]; then
    system_message "cpp-kit: still failing after $MAX_ATTEMPTS attempts, letting Claude stop. Run /cpp-kit:build to see the errors."
    return 0
  fi

  block() {
    echo $((attempts + 1)) >"$sd/attempts"
    {
      echo "cpp-kit: you are not done. $1 (attempt $((attempts + 1))/$MAX_ATTEMPTS)."
      echo "Fix the real cause. Do not comment out code, add casts or #pragma warning(disable), weaken or delete tests, or change compiler flags just to get green."
      echo "If the failure was there before your change and is unrelated, tell the user explicitly instead of hiding it."
      echo
      summarize "$LOG"
    } >&2
    exit 2
  }

  run_timed __build >"$LOG" 2>&1; rc=$?
  [ "$rc" = 200 ] && return 0
  [ "$rc" = 124 ] && echo "(build timed out after ${TIMEOUT}s)" >>"$LOG"
  [ "$rc" != 0 ] && block "The project does not compile"

  if [ "${CPPKIT_GATE_TESTS:-1}" = 1 ]; then
    run_timed __test >"$LOG" 2>&1; rc=$?
    case "$rc" in
      0) tests_msg=", tests pass" ;;
      200) tests_msg=" (no tests found)" ;;
      124) echo "(tests timed out after ${TIMEOUT}s)" >>"$LOG"; block "Tests time out" ;;
      *) block "It compiles, but tests fail" ;;
    esac
  fi

  echo 0 >"$sd/attempts"
  printf '%s' "$now" >"$sd/baseline"
  system_message "cpp-kit ✓ build OK$tests_msg"
  return 0
}

cmd_detect() {
  local bs; bs="$(build_system)"
  echo "build system : $bs"
  case "$bs" in
    cmake) echo "build dir    : $(cmake_build_dir)$([ -f "$(cmake_build_dir)/CMakeCache.txt" ] || echo ' (will be configured)')"; uses_qt && echo "qt           : project uses Qt; kit: ${CMAKE_PREFIX_PATH:-$(qt_kit_for_cmake || echo 'NOT FOUND (set CMAKE_PREFIX_PATH or QT_ROOT)')}" ;;
    qmake) echo "qmake        : $(find_qmake 2>/dev/null || echo 'NOT FOUND (set QMAKE)')" ;;
    custom) echo "build cmd    : $CPPKIT_BUILD" ;;
  esac
  [ -n "$CPPKIT_TEST" ] && echo "test cmd     : $CPPKIT_TEST"
  echo "clang-format : $(find_llvm_tool clang-format CLANG_FORMAT 2>/dev/null || echo 'not found')$(has_format_config . && echo ' (.clang-format present)' || echo ' (no .clang-format: auto-format off)')"
  echo "clang-tidy   : $(find_llvm_tool clang-tidy CLANG_TIDY 2>/dev/null || echo 'not found')"
  [ "$IS_WIN" = 1 ] && echo "visual studio: $(vs_path 2>/dev/null || echo 'not found')"
  return 0
}

# ---------------------------------------------------------------------------

case "$CMD" in
  __build) do_build ;;
  __test) do_test ;;
  detect) cmd_detect ;;
  build|test)
    run_timed __build >"$LOG" 2>&1; rc=$?
    if [ "$rc" = 200 ]; then cat "$LOG"; exit 0; fi
    if [ "$rc" != 0 ]; then echo "✗ build failed (exit $rc)"; summarize "$LOG"; echo; echo "Full log: $LOG"; exit 1; fi
    echo "✓ build OK"
    if [ "$CMD" = test ]; then
      run_timed __test >"$LOG" 2>&1; rc=$?
      case "$rc" in
        0) echo "✓ tests pass" ;;
        200) echo "– no tests found" ;;
        *) echo "✗ tests failed (exit $rc)"; summarize "$LOG"; echo; echo "Full log: $LOG"; exit 1 ;;
      esac
    fi
    ;;
  format) cmd_format "$@" ;;
  tidy) cmd_tidy "$@" ;;
  sanitize) cmd_sanitize ;;
  snapshot)
    cat >/dev/null 2>&1
    in_git || exit 0
    sd="$(state_dir)"; fingerprint >"$sd/baseline" 2>/dev/null; echo 0 >"$sd/attempts"
    ;;
  gate) cmd_gate ;;
  format-hook) cmd_format_hook ;;
  *) sed -n '2,25p' "$SELF" | sed 's/^# \{0,1\}//' ;;
esac
