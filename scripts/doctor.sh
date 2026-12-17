#!/bin/sh
# Read-only. No snapshots, account checks or model requests.
set -eu
cd "$(dirname "$0")/.."
PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

permissions() {
  status=$(cua-driver permissions status --json 2>/dev/null) || return 1
  for key in accessibility screen_recording; do
    [ "$(printf '%s' "$status" | plutil -extract "$key" raw -)" = true ] || return 1
  done
}
if [ "${1:-}" = --permissions ]; then
  permissions
  exit
fi

echo "Development"
if [ "$(uname -s)" = Darwin ] && [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ]; then
  echo "  macOS $(sw_vers -productVersion)"
else
  echo "  Building the Swift app requires macOS 14 or newer."
fi
if xcode-select -p >/dev/null 2>&1 && swiftc --version >/dev/null 2>&1; then
  echo "  Swift compiler available"
else
  echo "  Install Apple's Command Line Tools with xcode-select --install"
fi
if [ -x .venv/bin/python ] && .venv/bin/python -B -c 'import anthropic, PIL; import sys; print("  Python", sys.version.split()[0], "  anthropic", anthropic.__version__, "  Pillow", PIL.__version__)' 2>/dev/null; then
  echo "  Python imports working"
else
  echo "  Run make dev to prepare .venv with Python 3.12 and the pinned packages."
fi

echo "Live use (optional)"
if ! command -v cua-driver >/dev/null; then
  echo "  Run bash setup.sh to install Cua Driver."
elif permissions; then
  echo "  $(cua-driver --version) has Accessibility and Screen Recording."
else
  echo "  Check both macOS permissions with cua-driver permissions grant"
fi
if [ -s "$HOME/Library/Application Support/Approver/api_key" ]; then
  echo "  Saved API key present. Validity was not checked."
else
  echo "  No saved API key. Run bash setup.sh if you haven't signed in via ant."
fi
if [ -n "${ANTHROPIC_API_KEY:-}" ]; then
  echo "  ANTHROPIC_API_KEY is set for this shell. Finder does not inherit it."
fi
