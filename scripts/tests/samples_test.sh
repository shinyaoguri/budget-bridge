#!/usr/bin/env bash
# scripts/check-samples.sh のテスト。一時的なリポジトリで確かめる。
set -euo pipefail
check_samples="$(cd "$(dirname "$0")/.." && pwd)/check-samples.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# 手元の git の設定 (署名やフック) と、実際のリポジトリに影響されないようにする
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com
export GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE

failures=0
number=0

commit() { git add -A && git commit -q --allow-empty -m "$1"; }

# 見本 1 つを入れたリポジトリを作る
new_repository() {
    number=$((number + 1))
    git init -q "$work/repo$number"
    cd "$work/repo$number"
    mkdir -p Tests/Samples/format-1
    echo 元 >Tests/Samples/format-1/見本.json
    commit 見本
}

expect() {
    local name="$1" expected="$2" actual=通る
    "$check_samples" >"$work/log" 2>&1 || actual=落ちる
    if [[ $actual == "$expected" ]]; then return; fi
    failures=$((failures + 1))
    printf '失敗: %s\n  期待: %s\n  実際: %s\n' "$name" "$expected" "$actual" >&2
    cat "$work/log" >&2
}

new_repository
expect "タグが無い" 落ちる
git tag v0.1.0
expect "変えていない" 通る
echo 足す >Tests/Samples/format-1/新しい.json
echo コード >ほか.txt
commit 足す
expect "足しただけ" 通る
echo 直す >>Tests/Samples/format-1/新しい.json
commit 直す
expect "まだリリースしていない見本を変えた" 通る
git tag v0.2.0
echo 直す >>Tests/Samples/format-1/新しい.json
expect "リリースした見本を変えた (コミット前)" 落ちる
commit 直す
expect "リリースした見本を変えた" 落ちる

new_repository
git tag v0.9.0
git tag v0.10.0
git rm -q Tests/Samples/format-1/見本.json
commit 消す
expect "リリースした見本を消した" 落ちる

new_repository
git tag v0.1.0
git mv Tests/Samples/format-1/見本.json Tests/Samples/format-1/別名.json
commit 改名
expect "リリースした見本を改名した" 落ちる

if [[ $failures -gt 0 ]]; then exit 1; fi
echo "check-samples.sh のテストはすべて通った"
