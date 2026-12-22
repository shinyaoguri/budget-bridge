#!/usr/bin/env bash
# build/BudgetBridge.app を組み立てる。Xcode プロジェクトは持たない (docs/decisions/0007)。
set -euo pipefail
cd "$(dirname "$0")/.."

app=build/BudgetBridge.app
swift build --configuration release --product BudgetBridge
bin="$(swift build --configuration release --show-bin-path)/BudgetBridge"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/BudgetBridge"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint -s "$app/Contents/Info.plist"
# 自分の Mac で動かすための署名。配布用ではない
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
