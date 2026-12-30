#!/usr/bin/env bash
# CueKey-iOS Repeatable iOS Simulator QA & Visual Regression Gate
# Runs:
#   1. macOS SwiftPM `swift test` (CueKeyCore)
#   2. Boots iPhone SE (3rd generation) (375x667) Simulator
#   3. Runs `xcodebuild test` (CueKeyCoreTests + CueKeySimulatorTests):
#      - All 8 KeyboardViewController states in Light & Dark at 375pt width + PNG snapshots
#      - Real iOS App Group atomic IPC + Darwin Notification tests
#      - Real iOS Vision OCR + AnalyzeScreenshotIntent (PNG & HEIC + fileURL)
#      - Real iOS BackgroundVoiceBridge / VoiceRelayManager zero-keep-alive & 20ms VAD tests
#   4. Launches CueKeyApp in Simulator across all 4 Tabs (Light + Dark + zh-HK + en)
#      and captures real `xcrun simctl io screenshot` PNGs
#   5. Registers CueKeyKeyboard in Simulator AppleKeyboards & verifies system keyboard presence
#   6. Runs zero-secret audit & AppIntents trademark word audit

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${CUEKEY_QA_OUTPUT_DIR:-/tmp/cuekey-sim-qa}"
BUNDLE_ID="chat.jiaqi.cuekey"
KB_BUNDLE_ID="chat.jiaqi.cuekey.keyboard"
SIM_NAME="CueKey-iPhone-SE-3"

mkdir -p "$OUT_DIR"
rm -f "$OUT_DIR"/*.png

echo "=== [1/6] Running SwiftPM Core Unit Tests ==="
(cd "$REPO_ROOT" && swift test)

echo "=== [2/6] Finding / Booting iPhone SE (3rd generation) Simulator ==="
RUNTIME_ID="$(xcrun simctl list runtimes | grep -E "iOS [0-9]" | tail -n 1 | grep -oE 'com\.apple\.CoreSimulator\.SimRuntime\.iOS-[0-9-]+')"
if [ -z "$RUNTIME_ID" ]; then
  echo "ERROR: No iOS Simulator Runtime installed."
  exit 1
fi

SE_UDID="$(xcrun simctl list devices available | grep "$SIM_NAME" | head -n 1 | grep -oE '[A-F0-9-]{36}' || true)"
if [ -z "$SE_UDID" ]; then
  SE_UDID="$(xcrun simctl create "$SIM_NAME" "com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation" "$RUNTIME_ID")"
fi
echo "Using Simulator: $SIM_NAME ($SE_UDID) on $RUNTIME_ID"
xcrun simctl boot "$SE_UDID" 2>/dev/null || true
xcrun simctl bootstatus "$SE_UDID" -b

echo "=== [3/6] Running iOS Simulator XCTest Suite (CueKeyCoreTests + CueKeySimulatorTests) ==="
export CUEKEY_QA_OUTPUT_DIR="$OUT_DIR"
export TEST_RUNNER_CUEKEY_QA_OUTPUT_DIR="$OUT_DIR"
SIM_KEY_FILE="$HOME/.config/cuekey-sim/siliconflow.key"
if [ -f "$SIM_KEY_FILE" ]; then
  export TEST_RUNNER_CUEKEY_SIM_SILICONFLOW_KEY="$(tr -d '\r\n' < "$SIM_KEY_FILE")"
  echo "  Detected local simulator API key file (redacted); live E2E enabled."
  # Synthesize a real 16kHz mono PCM16 Chinese speech sample for live cloud ASR E2E test
  if command -v say >/dev/null 2>&1 && command -v afconvert >/dev/null 2>&1; then
    say -v "Eddy (Chinese (China mainland))" -o "$OUT_DIR/test_speech.aiff" "明天下午三点一起喝咖啡" 2>/dev/null || say -o "$OUT_DIR/test_speech.aiff" "hello coffee tomorrow afternoon" 2>/dev/null || true
    if [ -f "$OUT_DIR/test_speech.aiff" ]; then
      afconvert -f WAVE -d LEI16@16000 -c 1 "$OUT_DIR/test_speech.aiff" "$OUT_DIR/test_speech.wav" 2>/dev/null || true
      rm -f "$OUT_DIR/test_speech.aiff"
    fi
  fi
else
  echo "  No local simulator API key file; running offline/mock suite only."
fi
(cd "$REPO_ROOT" && xcodebuild test \
  -project CueKey.xcodeproj \
  -scheme CueKeyApp \
  -destination "platform=iOS Simulator,id=$SE_UDID" \
  -configuration Debug \
  -only-testing:CueKeyCoreTests \
  -only-testing:CueKeySimulatorTests \
  CODE_SIGNING_ALLOWED=NO)
unset TEST_RUNNER_CUEKEY_SIM_SILICONFLOW_KEY

echo "=== [4/6] Capturing Main App 4-Tab Screenshots (Light + Dark + zh-HK + en) ==="
APP_PATH="$(find "$HOME/Library/Developer/Xcode/DerivedData" -path "*/Build/Products/Debug-iphonesimulator/CueKeyApp.app" -maxdepth 5 2>/dev/null | head -n 1)"
if [ -z "$APP_PATH" ]; then
  echo "ERROR: Built CueKeyApp.app for iphonesimulator not found in DerivedData."
  exit 1
fi
xcrun simctl install "$SE_UDID" "$APP_PATH"

capture_tab() {
  local appearance="$1"
  local tab="$2"
  local lang="$3"
  local name="$4"
  local extra_arg="${5:-}"
  xcrun simctl terminate "$SE_UDID" "$BUNDLE_ID" 2>/dev/null || true
  xcrun simctl ui "$SE_UDID" appearance "$appearance"
  if [ -n "$extra_arg" ]; then
    xcrun simctl launch "$SE_UDID" "$BUNDLE_ID" -cuekey-qa-reset -cuekey-qa-tab "$tab" -cuekey-qa-lang "$lang" -cuekey-qa-theme "$appearance" "$extra_arg" >/dev/null
  else
    xcrun simctl launch "$SE_UDID" "$BUNDLE_ID" -cuekey-qa-reset -cuekey-qa-tab "$tab" -cuekey-qa-lang "$lang" -cuekey-qa-theme "$appearance" >/dev/null
  fi
  sleep 1.6
  xcrun simctl io "$SE_UDID" screenshot "$OUT_DIR/${name}.png" >/dev/null
  echo "  Captured ${name}.png"
}

for appearance in light dark; do
  capture_tab "$appearance" 0 zhCN "app_tab0_home_${appearance}"
  capture_tab "$appearance" 1 zhCN "app_tab1_profiles_${appearance}"
  capture_tab "$appearance" 2 zhCN "app_tab2_models_voice_${appearance}"
  capture_tab "$appearance" 2 zhCN "app_tab2_models_voice_bottom_${appearance}" "-cuekey-qa-scroll-voice"
  capture_tab "$appearance" 3 zhCN "app_tab3_system_${appearance}"
done

# Trilingual spot-checks (zh-HK & en)
capture_tab light 0 zhHK "app_tab0_home_zhHK"
capture_tab light 2 en "app_tab2_models_voice_en"
capture_tab light 3 en "app_tab3_system_en"

echo "=== [5/7] Registering CueKeyKeyboard & Running REAL CueKeyKeyboard.appex Survival Gate ==="
APPEX_CRASH_MARKER="$OUT_DIR/.appex_crash_marker"
touch "$APPEX_CRASH_MARKER"
xcrun simctl spawn "$SE_UDID" defaults write -g AppleKeyboards -array "$KB_BUNDLE_ID" "en_US@hw=Automatic;sw=QWERTY"
xcrun simctl spawn "$SE_UDID" defaults write -g AppleKeyboardsExpanded -int 1
xcrun simctl spawn "$SE_UDID" defaults write com.apple.keyboard.preferences AutomaticMinimizationEnabled -bool false
xcrun simctl terminate "$SE_UDID" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl ui "$SE_UDID" appearance light
xcrun simctl launch "$SE_UDID" "$BUNDLE_ID" -cuekey-qa-tab 0 -cuekey-qa-lang zhCN -cuekey-qa-theme light >/dev/null
sleep 1.8
xcrun simctl io "$SE_UDID" screenshot "$OUT_DIR/app_tab0_home_keyboard_enabled.png" >/dev/null
echo "  Captured app_tab0_home_keyboard_enabled.png"

echo "=== [6/7] Stress-Testing Independent CueKeyKeyboard.appex Process (Launch + Switch + Zero .ips Crashes) ==="
export CUEKEY_SC_OUT="$OUT_DIR"
export TEST_RUNNER_CUEKEY_SC_OUT="$OUT_DIR"
(cd "$REPO_ROOT" && xcodebuild test \
  -project CueKey.xcodeproj \
  -scheme CueKeyApp \
  -destination "platform=iOS Simulator,id=$SE_UDID" \
  -configuration Debug \
  -only-testing:CueKeyUITests/CueKeyShortcutsUITests/testRealKeyboardExtensionProcessLaunchAndSwitch \
  CODE_SIGNING_ALLOWED=NO)

NEW_KB_CRASHES="$(find "$HOME/Library/Logs/DiagnosticReports" -name 'CueKeyKeyboard*.ips' -newer "$APPEX_CRASH_MARKER" 2>/dev/null || true)"
if [ -n "$NEW_KB_CRASHES" ]; then
  echo "ERROR: Real CueKeyKeyboard.appex CRASHED during survival gate!"
  echo "$NEW_KB_CRASHES"
  exit 1
fi
if [ ! -f "$OUT_DIR/appex_real_keyboard_live.png" ]; then
  echo "ERROR: Missing appex_real_keyboard_live.png from real .appex survival test!"
  exit 1
fi
APPEX_PID="$(pgrep -f "CueKeyKeyboard.appex/CueKeyKeyboard" | tail -n 1 || true)"
if [ -n "$APPEX_PID" ] && command -v footprint >/dev/null 2>&1; then
  echo "  Measuring real CueKeyKeyboard.appex physical memory footprint (PID $APPEX_PID):"
  footprint "$APPEX_PID" 2>&1 | grep -E "CueKeyKeyboard|phys_footprint" | head -n 4 || true
fi
echo "  Real CueKeyKeyboard.appex survival gate PASSED (0 crash reports)!"

echo "=== [7/7] Running Secret, Shortcut Structure & AppIntents Trademark Audit ==="
if (cd "$REPO_ROOT" && git grep -nE -- "-----BEGIN (EC |RSA )?PRIVATE KEY-----|(sk|pk)-[A-Za-z0-9]{16,}|AuthKey_[A-Z0-9]{8,}\.p8" -- . ':!scripts/sim_qa.sh'); then
  echo "ERROR: Secret match detected!"
  exit 1
fi
ACTIONS_FILE="$APP_PATH/Metadata.appintents/extract.actionsdata"
if [ -f "$ACTIONS_FILE" ]; then
  if grep -iE "\b(apple|siri|iphone|ios)\b" "$ACTIONS_FILE"; then
    echo "ERROR: Trademark word found in extract.actionsdata!"
    exit 1
  fi
fi
python3 - "$REPO_ROOT/CueKeyApp/Resources/CueKeyAnalyzeScreenshot.shortcut" <<'PYEOF'
import os, plistlib, shutil, struct, subprocess, sys, tempfile

src = sys.argv[1]
data = open(src, "rb").read()
assert data[:4] == b"AEA1", "Shortcut must be Apple-signed AEA1"
auth_len = struct.unpack("<I", data[8:12])[0]
auth = plistlib.loads(data[12:12+auth_len])
cert_der = auth["SigningCertificateChain"][0]
tmp = tempfile.mkdtemp(prefix="cuekey-sc-verify-")
try:
    der_p = os.path.join(tmp, "leaf.der")
    pem_p = os.path.join(tmp, "leaf.pem")
    aar_p = os.path.join(tmp, "out.aar")
    out_d = os.path.join(tmp, "unpacked")
    os.makedirs(out_d, exist_ok=True)
    open(der_p, "wb").write(cert_der)
    pem = subprocess.check_output(["openssl", "x509", "-inform", "DER", "-in", der_p, "-pubkey", "-noout"])
    open(pem_p, "wb").write(pem)
    subprocess.run(["aea", "decrypt", "-i", src, "-o", aar_p, "-sign-pub", pem_p], check=True)
    subprocess.run(["aa", "extract", "-i", aar_p, "-d", out_d], check=True)
    wf = plistlib.load(open(os.path.join(out_d, "Shortcut.wflow"), "rb"))
    assert "WFWorkflowNoInputBehavior" not in wf, f"Must NOT set WFWorkflowNoInputBehavior: {wf.get('WFWorkflowNoInputBehavior')}"
    assert len(wf.get("WFWorkflowInputContentItemClasses", [])) >= 10, "WFWorkflowInputContentItemClasses must match native Apple shortcut"
    assert wf.get("WFWorkflowMinimumClientVersion", 9999) <= 900, "WFWorkflowMinimumClientVersion should be <= 900"
    actions = wf["WFWorkflowActions"]
    assert len(actions) == 2
    assert actions[0]["WFWorkflowActionIdentifier"] == "is.workflow.actions.takescreenshot"
    a0_uuid = actions[0]["WFWorkflowActionParameters"]["UUID"]
    assert actions[1]["WFWorkflowActionIdentifier"] == "chat.jiaqi.cuekey.AnalyzeScreenshotIntent"
    p1 = actions[1]["WFWorkflowActionParameters"]
    desc = p1["AppIntentDescriptor"]
    assert desc["BundleIdentifier"] == "chat.jiaqi.cuekey"
    assert desc["AppIntentIdentifier"] == "AnalyzeScreenshotIntent"
    expected_team = os.environ.get("CUEKEY_TEAM_ID", "").strip()
    team_id = desc.get("TeamIdentifier", "")
    if expected_team:
        assert team_id == expected_team, f"Expected TeamIdentifier {expected_team}, got {team_id}"
    else:
        assert len(team_id) == 10 and team_id.isalnum(), f"Invalid TeamIdentifier: {team_id}"
    shot = p1["screenshot"]
    assert shot["WFSerializationType"] == "WFTextTokenAttachment"
    assert shot["Value"]["Type"] == "ActionOutput"
    assert shot["Value"]["OutputUUID"] == a0_uuid
    print("  Verified signed CueKeyAnalyzeScreenshot.shortcut structure OK!")
finally:
    shutil.rmtree(tmp, ignore_errors=True)
PYEOF

echo "=== [8/8] Running Maestro Declarative iOS E2E Gate (.maestro/) ==="
if command -v maestro >/dev/null 2>&1 || [ -x "$HOME/.maestro/bin/maestro" ]; then
  CUEKEY_SIM_UDID="$SE_UDID" CUEKEY_QA_OUTPUT_DIR="$OUT_DIR" "$REPO_ROOT/scripts/maestro_qa.sh"
else
  echo "  WARNING: Maestro CLI not installed; skipping Step 8 (.maestro/). Install via https://get.maestro.mobile.dev"
fi

echo ""
echo "=== QA COMPLETE ==="
echo "Screenshots saved to: $OUT_DIR"
ls -la "$OUT_DIR"/*.png
