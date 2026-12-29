#!/usr/bin/env bash
# build/BudgetBridge.app と、その dSYM の build/BudgetBridge.dSYM.zip を組み立てる。Xcode プロジェクトは持たない (docs/decisions/0007)。
#
#   VERSION         Info.plist に書く版。既定の 0.0.0 は「リリースした版ではない」の意味
#   SIGN_IDENTITY   署名に使う証明書。既定の - は、この Mac で動かすためだけの署名 (ad hoc)
set -euo pipefail
cd "$(dirname "$0")/.."

version="${VERSION:-0.0.0}"
identity="${SIGN_IDENTITY:--}"
if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "版の綴りとして読めない: $version (例 0.1.0)" >&2
    exit 1
fi

app=build/BudgetBridge.app
swift build --configuration release --product BudgetBridge
bin="$(swift build --configuration release --show-bin-path)/BudgetBridge"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/BudgetBridge"
# シンボリックリンクを保って写す
sparkle="$app/Contents/Frameworks/Sparkle.framework"
ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$sparkle"
# サンドボックスのアプリだけが使う部品
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"
# 同梱したものの著作権の表示。「オープンソースライセンス」の画面で見せる
install -m 644 .build/checkouts/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
# 使うのは Assets.car と AppIcon.icns だけ。Info.plist に足す値は Resources/Info.plist に書いてある。
# パスは絶対で渡す。実際に働く常駐のプロセスが、相対パスを前に呼ばれた場所から探すことがある
xcrun actool "$PWD/Resources/AppIcon.icon" --compile "$PWD/$app/Contents/Resources" --app-icon AppIcon \
    --platform macosx --minimum-deployment-target 26.0 --target-device mac \
    --output-partial-info-plist "$PWD/build/icon-info.plist" --output-format human-readable-text --errors --warnings
# actool は、名前が合わないとアイコンを作らずに成功で終わる
for icon in Assets.car AppIcon.icns; do
    if [[ ! -s "$app/Contents/Resources/$icon" ]]; then
        echo "アイコンを作れなかった: $icon" >&2
        exit 1
    fi
done
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$version" "$app/Contents/Info.plist"
plutil -lint -s "$app/Contents/Info.plist"

# 公証には Hardened Runtime が要る。手元の組み立てでも有効にして、リリースとの差を減らす
sign=(codesign --force --options runtime --sign "$identity")
# 公証にはタイムスタンプも要るが、ad hoc の署名には付けられない
[[ $identity == - ]] || sign+=(--timestamp)
# 中から順に署名する。--deep は、中の部品にも外側と同じ設定を当てるので使わない
for part in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle"; do
    "${sign[@]}" "$part"
done
# ad hoc の署名には開発者の印が無く、そのままでは同梱した Sparkle の読み込みを macOS が断る
[[ $identity != - ]] || sign+=(--entitlements Resources/AdHoc.entitlements)
"${sign[@]}" "$app"
codesign --verify --strict --deep "$app"
./scripts/make-dsym.sh "$bin" "$app/Contents/MacOS/BudgetBridge" build/BudgetBridge.dSYM.zip
echo "$app"
