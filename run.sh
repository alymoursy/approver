#!/bin/sh
set -e
# Runs the Approver engine without the app: ./run.sh approve  or  ./run.sh deny
cd "$(dirname "$0")"
case "$*" in
  ""|-h|--help)
    echo 'usage: ./run.sh approve | deny | threads <bundle-id>'
    echo 'Run make dev to build and test, or bash setup.sh to set up live operation.'
    exit 0 ;;
esac
sh scripts/bootstrap.sh
exec .venv/bin/python approver.py "$@"
