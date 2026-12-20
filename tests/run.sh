#!/usr/bin/env bash
# common/steam 测试：编译假 steam_api 动态库 + Zan 测试程序，逐用例运行（每用例一个进程）。
# 用法：tests/run.sh        需要 clang 与 ~/Desktop/zan-lang/build/zanc
set -euo pipefail
cd "$(dirname "$0")"
ZAN_HOME="${ZAN_HOME:-$(cd "$(dirname "$0")" && while [ "$PWD" != "/" ] && [ ! -d "$PWD/zan-lang" ]; do cd ..; done; [ -d "$PWD/zan-lang" ] && echo "$PWD/zan-lang" || echo "$HOME/Desktop/zan-lang")}"
ZAN_PACKAGES_DIR="${ZAN_PACKAGES_DIR:-$(dirname "$ZAN_HOME")/zan-packages-split}"
ZAN_PKG_ARGS=()
[ -d "$ZAN_PACKAGES_DIR" ] && ZAN_PKG_ARGS=(--pkg-dir "$ZAN_PACKAGES_DIR")
OUT=build
mkdir -p "$OUT"
case "$(uname)" in
  Darwin) EXT=dylib ;;
  *) EXT=so ;;
esac
CFLAGS="-shared -fPIC -fvisibility=hidden -Wall -Werror"
clang $CFLAGS -o "$OUT/libfake_steam.$EXT" fake_steam_api.c
clang $CFLAGS -DFAKE_OLD_SDK -o "$OUT/libfake_steam_old.$EXT" fake_steam_api.c
printf 'int not_steam(void){return 0;}\n' > "$OUT/empty.c"
clang $CFLAGS -o "$OUT/libempty.$EXT" "$OUT/empty.c"

# 与游戏相同的发行构建参数（--publish --no-strict-null --link-mode static），保证测的是发行形态。
"$ZAN_HOME/build/zanc" zan ../src --auto-stdlib --package-project "$ZAN_HOME" "${ZAN_PKG_ARGS[@]}" --publish --no-strict-null --link-mode static -o "$OUT/steam_tests" 2>&1 \
  | grep -v -E "debug info with an invalid version|duplicate libraries|nounwind|^Optimization report|^  (Escape|ARC|DCE|Devirt):|^Published" || true
test -x "$OUT/steam_tests"

ABS="$(cd "$OUT" && pwd)"
fail=0
run() { # case lib [env...]
  local c="$1" lib="$2"; shift 2
  if ! env -u ZAN_STEAM_LIB -u SteamAppId ZST_CASE="$c" ZST_LIB="$lib" "$@" "$ABS/steam_tests"; then
    echo "!! case $c failed"; fail=1
  fi
}
run nolib ""
run default ""
run nosym "$ABS/libempty.$EXT"
run initfail "$ABS/libfake_steam.$EXT" FAKE_STEAM_INIT=2
run restart "$ABS/libfake_steam.$EXT" FAKE_STEAM_RESTART=1
run happy "$ABS/libfake_steam.$EXT"
run old "$ABS/libfake_steam_old.$EXT"
# ZAN_STEAM_LIB 环境变量覆盖默认搜索
if ! env ZAN_STEAM_LIB="$ABS/libfake_steam.$EXT" ZST_CASE=envlib ZST_LIB="$ABS/libfake_steam.$EXT" "$ABS/steam_tests"; then
  echo "!! case envlib failed"; fail=1
fi
if [ "$fail" -ne 0 ]; then echo "STEAM TESTS FAILED"; exit 1; fi
echo "ALL STEAM TESTS PASSED"
