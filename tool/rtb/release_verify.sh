#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
exec python tool/rtb/release_verify.py "$@"
