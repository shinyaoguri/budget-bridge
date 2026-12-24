#!/usr/bin/env bash
# scripts/make-dsym.sh のテスト。小さな実行ファイルで確かめる。
set -euo pipefail
make_dsym="$(cd "$(dirname "$0")/.." && pwd)/make-dsym.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cd "$work"

failures=0
fail() {
    failures=$((failures + 1))
    echo "失敗: $1" >&2
}

# 実行ファイルを作る。引数は名前と、main が返す値
make_binary() {
    echo "int main(void) { return $2; }" >"$1.c"
    xcrun clang -g -c "$1.c" -o "$1.o"
    xcrun clang "$1.o" -o "$1"
}

# 失敗し、理由を出し、前からあった zip も残さないことを確かめる
expect_failure() {
    local name="$1" reason="$2"
    shift 2
    echo "前の dSYM" >out.zip
    if "$make_dsym" "$@" out.zip >log 2>&1; then fail "$name: 成功した"; fi
    grep -qF "$reason" log || fail "$name: 理由が出ていない: $(cat log)"
    [[ ! -e out.zip ]] || fail "$name: zip が残っている"
}

make_binary app 0
make_binary other 1

# 配るときと同じく、写してから署名する
mkdir shipped
cp app shipped/app
codesign --force --sign - shipped/app 2>/dev/null
if "$make_dsym" app shipped/app out.zip >log 2>&1; then
    ditto -x -k out.zip unpacked
    [[ "$(xcrun dwarfdump --uuid unpacked/app.dSYM | awk '{ print $2 }')" == \
        "$(xcrun dwarfdump --uuid shipped/app | awk '{ print $2 }')" ]] || fail "zip の中の dSYM の UUID が違う"
    xcrun dwarfdump --debug-line unpacked/app.dSYM | grep -F 'name: "app.c"' >/dev/null || fail "zip の中の dSYM から行を調べられない"
else
    fail "対になる実行ファイルで作れない: $(cat log)"
fi

expect_failure "別の組み立ての実行ファイル" "UUID が、配る実行ファイルと合わない" other shipped/app
xcrun strip -S -o stripped app
expect_failure "デバッグ情報を除いた実行ファイル" "行の情報が無い" stripped shipped/app
expect_failure "配る実行ファイルが無い" "No such file" app missing

if [[ $failures -gt 0 ]]; then
    echo "$failures 件が失敗" >&2
    exit 1
fi
echo "make-dsym.sh のテストはすべて通った"
