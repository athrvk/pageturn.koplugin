#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Makes dist/pageturn.koplugin.zip from the last commit, and its checksum.
# Only what the plugin needs on a device goes in; files that aren't committed don't.
set -eu
cd "$(dirname "$0")/.."
name=pageturn.koplugin
mkdir -p dist
rm -f "dist/$name.zip" "dist/$name.zip.sha256"
if [ -n "$(git status --porcelain)" ]; then
    echo "Note: there are changes that aren't committed. They are not in the zip." >&2
fi
git archive --format=zip --prefix="$name/" -o "dist/$name.zip" HEAD -- \
    LICENSE README.md _meta.lua main.lua curl.lua motion.lua pacer.lua pages.lua paged.lua turn.lua
(cd dist && sha256sum "$name.zip" > "$name.zip.sha256")
cat "dist/$name.zip.sha256"
