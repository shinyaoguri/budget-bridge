#!/usr/bin/env bash
# リリースに入った見本 (Tests/Samples/) が、変わらずに残っているか確かめる (docs/decisions/0098)。
# 読めなくしてしまった変更が、見本も一緒に直して通ることを防ぐ。足すのは自由。
#
#   scripts/check-samples.sh    今いるリポジトリの、作業中のファイルを調べる
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
samples=Tests/Samples

# タグを取得していないと、何も比べないまま通ってしまう
tag="$(git tag --merged HEAD --sort=-version:refname | awk '/^v[0-9]+\.[0-9]+\.[0-9]+$/ && !found++')"
if [[ -z $tag ]]; then
    echo "check-samples.sh: リリースのタグが無い。git fetch --tags で取得する" >&2
    exit 1
fi

# 先に変数へ受ける。git diff の失敗を「変更が無い」と取り違えないため
changed="$(git -c core.quotePath=false diff --no-renames --diff-filter=a --name-status "$tag" -- "$samples")"
if [[ -n $changed ]]; then
    {
        echo "$tag に入っている見本が変わっている (M: 変更、D: 削除):"
        echo "$changed"
        echo "見本ではなくアプリを直す。読めるものを増やしたときは、新しいファイルを足す (docs/folder-format.md の「互換性」)"
    } >&2
    exit 1
fi
