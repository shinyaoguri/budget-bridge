#!/usr/bin/env bash
# scripts/make-appcast.sh のテスト。小さな偽のアプリで確かめる。swift build の後に呼ぶ。
set -euo pipefail
make_appcast="$(cd "$(dirname "$0")/.." && pwd)/make-appcast.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# RFC 8032 に載っている、試験用の鍵
key() { xxd -r -p <<<"$1" | base64; }
private="$(key 9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60)"
public="$(key d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a)"
other="$(key 4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb)"

failures=0
fail() {
    failures=$((failures + 1))
    echo "失敗: $1" >&2
}

# 偽のアプリの zip を作る。引数は Info.plist に書く公開鍵 (空なら書かない)
make_zip() {
    local app="$work/BudgetBridge.app"
    rm -rf "$app" "$work/build"
    mkdir -p "$app/Contents/MacOS" "$work/build"
    cp /usr/bin/true "$app/Contents/MacOS/BudgetBridge"
    plutil -create xml1 "$app/Contents/Info.plist"
    local pair
    for pair in CFBundleExecutable=BudgetBridge CFBundleIdentifier=com.example.appcast-test CFBundleName=BudgetBridge \
        CFBundlePackageType=APPL CFBundleShortVersionString=0.2.0 CFBundleVersion=0.2.0 LSMinimumSystemVersion=26.0 \
        SUFeedURL=https://example.com/appcast.xml ${1:+"SUPublicEDKey=$1"}; do
        plutil -insert "${pair%%=*}" -string "${pair#*=}" "$app/Contents/Info.plist"
    done
    codesign --force --sign - "$app" 2>/dev/null
    ditto -c -k --keepParent "$app" "$work/build/BudgetBridge-0.2.0.zip"
}

run() {
    BUILD_DIR="$work/build" RELEASES_URL=https://example.com/releases VERSION=0.2.0 SPARKLE_PRIVATE_KEY="$1" \
        "$make_appcast" "$work/notes.md" >"$work/log" 2>&1
}

expect_failure() {
    if run "$2"; then fail "$1: 成功した"; fi
    [[ ! -e $work/build/appcast.xml ]] || fail "$1: 更新情報が残っている"
}

printf '## 直したこと\n\n- 試験用の変更\n' >"$work/notes.md"

make_zip "$public"
if run "$private"; then
    for part in '試験用の変更' '<link>https://example.com/releases/tag/v0.2.0</link>' '<sparkle:minimumSystemVersion>26.0'; do
        grep -qF "$part" "$work/build/appcast.xml" || fail "更新情報に $part が無い"
    done
else
    fail "対になる鍵で作れない"
    cat "$work/log" >&2
fi
rm -f "$work/build/appcast.xml"
expect_failure "鍵が食い違う" "$other"
expect_failure "鍵が無い" ""
make_zip ""
expect_failure "アプリに公開鍵が無い" "$private"

if [[ $failures -gt 0 ]]; then
    echo "$failures 件が失敗" >&2
    exit 1
fi
echo "make-appcast.sh のテストはすべて通った"
