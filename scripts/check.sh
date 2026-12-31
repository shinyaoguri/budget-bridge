#!/usr/bin/env bash
# 検証の実体。手元と CI (.github/workflows/ci.yml) で同じものを使う。
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== 整形の検査"
swift format lint --strict --recursive Package.swift Sources Tests

echo "== リリースの版とノートのテスト"
./scripts/tests/release_test.sh

echo "== リリースした見本が変わっていないか"
./scripts/tests/samples_test.sh
./scripts/check-samples.sh

echo "== dSYM のテスト"
./scripts/tests/dsym_test.sh

echo "== Gmail の取り込みのテスト"
node --test "gmail-import/tests/*.test.mjs"

echo "== スマホの AI 向けのスキルのテスト"
python3 scripts/tests/skill_test.py

echo "== 画面を PR に載せるスクリプトのテスト"
node --test scripts/tests/shots.test.mjs

echo "== ビルドとテスト"
swift test

echo "== 更新情報のテスト"
./scripts/tests/appcast_test.sh
