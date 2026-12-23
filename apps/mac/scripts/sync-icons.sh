#!/usr/bin/env bash
# Copies design's generated icon set into SottoUI unchanged. Run after design regenerates it
# (design/icons/make-icons.ts); IconSyncTests fails until the copy matches.
#
#   apps/mac/scripts/sync-icons.sh
set -euo pipefail
cd "$(dirname "$0")/.."
cp ../../design/icons/swift/SottoIcons.generated.swift Sources/SottoUI/Theme/SottoIcons.generated.swift
echo "copied SottoIcons.generated.swift"
