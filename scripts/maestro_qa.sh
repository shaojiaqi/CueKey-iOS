#!/usr/bin/env bash
# CueKey-iOS Declarative Maestro E2E QA Gate
# Runs all YAML flows in .maestro/ against the booted iPhone SE (3rd generation) Simulator.
# Exits non-zero on any flow failure so it blocks release when called standalone or from scripts/sim_qa.sh.

set -euo pipefail

export PATH="$HOME/.maestro/bin:/opt/homebrew/bin:$PATH"
export MAESTRO_CLI_NO_ANALYTICS=1
export MAESTRO_CLI_ANALYSIS_NOTIFICATION_DISABLED=true

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${CUEKEY_QA_OUTPUT_DIR:-/tmp/cuekey-sim-qa}"
MAESTRO_OUT_DIR="$OUT_DIR/maestro"
SIM_NAME="CueKey-iPhone-SE-3"
BUNDLE_ID="chat.jiaqi.cuekey"

if ! command -v maestro >/dev/null 2>&1; then
  echo "ERROR: maestro CLI not found in PATH ($HOME/.maestro/bin:/opt/homebrew/bin)."
  echo "Install via: curl -fsSL https://get.maestro.mobile.dev | bash"
  exit 1
fi

mkdir -p "$MAESTRO_OUT_DIR"

SE_UDID="${CUEKEY_SIM_UDID:-}"
if [ -z "$SE_UDID" ]; then
  SE_UDID="$(xcrun simctl list devices booted | grep "$SIM_NAME" | head -n 1 | grep -oE '[A-F0-9-]{36}' || true)"
fi
if [ -z "$SE_UDID" ]; then
  SE_UDID="$(xcrun simctl list devices available | grep "$SIM_NAME" | head -n 1 | grep -oE '[A-F0-9-]{36}' || true)"
fi
if [ -z "$SE_UDID" ]; then
  echo "ERROR: Simulator '$SIM_NAME' not found. Run scripts/sim_qa.sh first."
  exit 1
fi

xcrun simctl boot "$SE_UDID" 2>/dev/null || true
xcrun simctl bootstatus "$SE_UDID" -b

# Ensure latest Debug simulator build is installed if present
APP_PATH="$(find "$HOME/Library/Developer/Xcode/DerivedData" -path "*/Build/Products/Debug-iphonesimulator/CueKeyApp.app" -maxdepth 5 2>/dev/null | head -n 1 || true)"
if [ -n "$APP_PATH" ]; then
  xcrun simctl install "$SE_UDID" "$APP_PATH"
fi

xcrun simctl ui "$SE_UDID" appearance light
xcrun simctl terminate "$SE_UDID" "$BUNDLE_ID" 2>/dev/null || true

echo "=== Running Maestro Declarative E2E Suite ($(maestro --version)) on $SE_UDID ==="
(cd "$OUT_DIR" && maestro --device "$SE_UDID" test --debug-output "$MAESTRO_OUT_DIR" "$REPO_ROOT/.maestro")
echo "=== Maestro E2E Gate PASSED ==="
