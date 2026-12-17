#!/bin/sh
# Shared by the developer build, installer and CLI. No app or account setup.
set -eu
cd "$(dirname "$0")/.."

if [ ! -x .venv/bin/python ]; then
  if [ -z "${PYTHON:-}" ]; then
    PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
    if command -v python3.12 >/dev/null; then
      PYTHON=python3.12
    elif python3 -c 'import sys; sys.exit(sys.version_info[:2] != (3, 12))' 2>/dev/null; then
      PYTHON=python3
    elif command -v brew >/dev/null; then
      brew install python@3.12
      PYTHON="$(brew --prefix python@3.12)/bin/python3.12"
    else
      echo "Install Python 3.12 from python.org or run 'brew install python@3.12', then retry." >&2
      exit 1
    fi
  fi
  if ! "$PYTHON" -c 'import sys; sys.exit(sys.version_info[:2] != (3, 12))'; then
    echo "Set PYTHON to the path of a Python 3.12 interpreter." >&2
    exit 1
  fi
  "$PYTHON" -m venv .venv
fi

# pip skips satisfied pins, and retries partial installs on the next run.
.venv/bin/python -m pip install --disable-pip-version-check -q -r requirements.txt
