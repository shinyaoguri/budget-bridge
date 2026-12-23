#!/usr/bin/env bash
# 更新情報 build/appcast.xml を作る。アプリはこれを読んで、新しい版を知る (docs/decisions/0034)。
#
#   scripts/make-appcast.sh <変更内容>    release.sh changes の出力。アプリ内の更新の案内に出る
#
#   VERSION               版 (例 0.1.0)。build/BudgetBridge-<VERSION>.zip を使う
#   SPARKLE_PRIVATE_KEY   更新用の秘密鍵。Resources/Info.plist の SUPublicEDKey と対になるもの
#   RELEASES_URL          Release の場所。手元で更新を試すときに変える
#   BUILD_DIR             zip のある、出力先のフォルダ。テストで変える
set -euo pipefail
cd "$(dirname "$0")/.."

for name in VERSION SPARKLE_PRIVATE_KEY; do
    if [[ -z ${!name:-} ]]; then
        echo "$name が要る" >&2
        exit 1
    fi
done
notes="${1:?使い方: make-appcast.sh <変更内容>}"
releases="${RELEASES_URL:-https://github.com/shinyaoguri/budget-bridge/releases}"
build="${BUILD_DIR:-build}"
name="BudgetBridge-$VERSION"
appcast="$build/appcast.xml"

# フォルダの中の zip をすべて載せる道具なので、この版だけを入れる
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cp "$build/$name.zip" "$work/"
cp "$notes" "$work/$name.md"
rm -f "$appcast"
printf '%s\n' "$SPARKLE_PRIVATE_KEY" |
    .build/artifacts/sparkle/Sparkle/bin/generate_appcast --ed-key-file - --embed-release-notes \
        --download-url-prefix "$releases/download/v$VERSION/" --link "$releases/tag/v$VERSION" \
        -o "$appcast" "$work"

# 鍵が食い違っても、道具は警告するだけで、署名の無いものを作る
for part in "<sparkle:version>$VERSION</sparkle:version>" 'sparkle:edSignature="' \
    "url=\"$releases/download/v$VERSION/$name.zip\""; do
    if ! grep -qF "$part" "$appcast"; then
        echo "更新情報に $part が無い。鍵が Info.plist の SUPublicEDKey と対になっているか確かめる (docs/releasing.md)" >&2
        rm -f "$appcast"
        exit 1
    fi
done
echo "$appcast"
