#!/usr/bin/env bash
# 組み立てた build/BudgetBridge.app が起動するかを確かめる。
#
# 起動しない版が自動の更新で入ると、アプリの中からは直せなくなる (docs/decisions/0034)。
# 同梱や署名の誤りは、組み立てと署名の検査を通っても、起動したときに初めて現れる。
set -euo pipefail
cd "$(dirname "$0")/.."

app="${1:-build/BudgetBridge.app}"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/root"

# 選んである場所と更新の設定を変えずに、空のフォルダで開く
"$app/Contents/MacOS/BudgetBridge" -rootPath "$work/root" -SUEnableAutomaticChecks NO >"$work/log" 2>&1 &
pid=$!
sleep 5
if ! kill -0 "$pid" 2>/dev/null; then
    status=0
    wait "$pid" || status=$?
    echo "起動してすぐに終わった (終了コード $status): $app" >&2
    cat "$work/log" >&2
    exit 1
fi
kill "$pid"
wait "$pid" 2>/dev/null || true
echo "起動した: $app"
