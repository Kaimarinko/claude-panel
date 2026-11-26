#!/bin/zsh
# Test, build a release binary, wrap it in a signed .app, install to ~/Applications, launch.
# Signs with the "Claude Panel Local" identity if present (keeps Accessibility permission across rebuilds), else ad hoc.
set -euo pipefail

[[ -n ${HOME:-} && -d $HOME ]] || { echo "HOME not set" >&2; exit 1; }

ROOT="${0:A:h}"
APP_NAME="Claude Panel"
DEST="$HOME/Applications/$APP_NAME.app"
STAGE="$ROOT/.build/$APP_NAME.app"

cd "$ROOT"
attempt=1
while true; do
    set +e
    TEST_OUT="$(swift test 2>&1)"
    TEST_RC=$?
    set -e
    if (( TEST_RC == 0 )); then
        print -r -- "$TEST_OUT" | tail -5
        break
    fi
    # Two forms of the same Command Line Tools flake: the macro plugin not loading, and the
    # compiler crashing with "error: fatalError" while building the tests. Neither is a test failure.
    if [[ "$TEST_OUT" == *"plugin for module 'TestingMacros' not found"* || "$TEST_OUT" == *"error: fatalError"* ]]; then
        if (( attempt >= 6 )); then
            print -r -- "$TEST_OUT"
            echo "build.sh: swift test hit the TestingMacros toolchain flake on all 6 attempts" >&2
            exit 1
        fi
        echo "swift test hit the TestingMacros flake (attempt $attempt of 6), retrying..."
        attempt=$((attempt + 1))
        continue
    fi
    print -r -- "$TEST_OUT"
    echo "build.sh: tests failed" >&2
    exit 1
done
swift build -c release --product ClaudePanel
BIN="$(swift build -c release --show-bin-path)/ClaudePanel"

rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS"
cp "$BIN" "$STAGE/Contents/MacOS/ClaudePanel"
cp "$ROOT/Resources/Info.plist" "$STAGE/Contents/Info.plist"
IDS=("${(@f)$( { security find-identity -p codesigning 2>/dev/null || true; } | awk '/"Claude Panel Local"/ && !seen[$2]++ {print $2}')}")
IDS=(${IDS:#})
(( ${#IDS} > 1 )) && echo "WARNING: ${#IDS} distinct \"Claude Panel Local\" identities found; trying each in turn." >&2
SIGNED=0
for SIGN_ID in $IDS; do
    if codesign --force --sign "$SIGN_ID" "$STAGE"; then
        SIGNED=1
        break
    fi
    echo "WARNING: signing with $SIGN_ID failed (expired certificate?)." >&2
done
(( ${#IDS} == 0 )) && echo "WARNING: no \"Claude Panel Local\" signing identity found; signing ad hoc." >&2
(( ${#IDS} > 0 && ! SIGNED )) && echo "WARNING: no \"Claude Panel Local\" identity could sign; falling back to ad hoc." >&2
if (( ! SIGNED )); then
    echo "WARNING: Accessibility permission (auto-send) will NOT survive rebuilds." >&2
    codesign --force --sign - "$STAGE"
fi
codesign -dr - "$STAGE"

osascript -e 'quit app id "com.kaimarinko.claudepanel"' 2>/dev/null || true
pkill -x ClaudePanel || true
tries=0
while pgrep -x ClaudePanel >/dev/null; do
    tries=$((tries + 1))
    if (( tries > 50 )); then
        pkill -9 -x ClaudePanel || true
        sleep 0.5
        break
    fi
    sleep 0.1
done
mkdir -p "$HOME/Applications"
rm -rf "$DEST"
cp -R "$STAGE" "$DEST"
open "$DEST"
echo "Installed and launched: $DEST"
