#!/bin/bash
# Guided setup for live use. For development, use make dev.
set -e
cd "$(dirname "$0")"
APP_DIR="$HOME/Library/Application Support/Approver"
step() { printf '\n==> %s\n' "$1"; }

case "${1:-}" in
  -h|--help)
    echo "bash setup.sh   Install and open Approver, set up Claude and Cua Driver"
    echo "make dev        Build and test locally without accounts or Mac permissions"
    echo "make doctor     Check prerequisites without changing anything"
    exit 0 ;;
  "") ;;
  *) echo "Unknown option. Run bash setup.sh --help" >&2; exit 1 ;;
esac
if [ "$(uname -s)" != Darwin ] || [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
  echo "Approver needs macOS 14 or newer."; exit 1
fi
case "$PWD/" in
  "$HOME/Downloads/"*|"$HOME/Desktop/"*|"$HOME/Documents/"*)
    echo "Move this folder to ~/approver and run bash setup.sh again."
    echo "The app runs from this folder and macOS may block access here."
    exit 1;;
esac

step "Apple's Command Line Tools"
if ! xcode-select -p >/dev/null 2>&1; then
  xcode-select --install || true
  echo "Click Install in the window that opened. When it finishes, run bash setup.sh again."; exit 1
fi

# Match the app's driver search path, including Intel Homebrew.
export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
step "Python environment and Approver.app"
/bin/sh ./build.sh

step "Cua Driver (reads and clicks windows in the background)"
if [ ! -x "$HOME/.local/bin/cua-driver" ] && [ ! -x /opt/homebrew/bin/cua-driver ] && [ ! -x /usr/local/bin/cua-driver ]; then
  installer=$(curl -fsSL https://cua.ai/driver/install.sh)
  CUA_DRIVER_RS_VERSION=0.52.11 /bin/bash -c "$installer"
fi
if ! command -v cua-driver >/dev/null; then
  echo "Cua Driver didn't install. Check your internet connection, then run setup again."; exit 1
fi

step "Signing in to Claude"
# Finder doesn't inherit credentials or model overrides from Terminal.
unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN ANTHROPIC_BASE_URL ANTHROPIC_PROFILE ANTHROPIC_CONFIG_DIR APPROVER_MODEL
signed_in() {
  .venv/bin/python -c 'import approver, anthropic
anthropic.Anthropic(timeout=15, max_retries=0).models.retrieve(approver.MODEL)' >/dev/null 2>&1
}
if ! signed_in; then
  echo "Paste your Claude API key to save it in ~/Library/Application Support/Approver/api_key."
  echo "Or press Return to sign in with your browser instead."
  read -r -s -p "API key (hidden): " key; echo
  if [ -n "$key" ]; then
    if ! ANTHROPIC_API_KEY="$key" signed_in; then
      echo "Couldn't verify model access. Check the key and connection, then retry. No key was saved."
      exit 1
    fi
    mkdir -p "$APP_DIR"
    (umask 077 && printf '%s' "$key" > "$APP_DIR/api_key" && chmod 600 "$APP_DIR/api_key")
    unset key
  else
    if [ -s "$APP_DIR/api_key" ]; then
      echo "Your saved key takes priority over browser login. Move $APP_DIR/api_key aside and rerun setup."
      exit 1
    fi
    if ! command -v ant >/dev/null; then
      if ! command -v brew >/dev/null; then
        echo "Browser sign-in needs the Anthropic ant CLI. Install Homebrew from https://brew.sh or use an API key."
        exit 1
      fi
      brew install anthropics/tap/ant
    fi
    ant auth login
    if ! signed_in; then
      echo "Couldn't verify model access. Check your Claude account and connection, then rerun setup."; exit 1
    fi
  fi
fi
echo "Claude model access verified."

step "Mac permissions for Cua Driver (Accessibility and Screen Recording)"
if ! sh scripts/doctor.sh --permissions; then
  echo "Enable both switches for Cua Driver and reopen it if macOS asks."
  cua-driver permissions grant || true
  if ! sh scripts/doctor.sh --permissions; then
    echo "Both permissions are required. Finish granting them and run bash setup.sh again."
    exit 1
  fi
fi

step "Opening Approver"
open "${APPROVER_INSTALL_DIR:-/Applications}/Approver.app"
echo "Review the selected apps before enabling a mode. Claude receives screenshots and window text."
