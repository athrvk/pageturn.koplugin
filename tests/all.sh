#!/bin/bash
# Runs the given "test KEY=VALUE" lines side by side: all.sh "pages" "turn SEED=1" ...
D=$(cd "$(dirname "$0")" && pwd); O=$(mktemp -d); i=0
for t in "$@"; do i=$((i+1)); bash "$D/run.sh" $t > "$O/$i" 2>&1 & done; wait; cat "$O"/*; ! grep -qE "^FAIL|rc=[1-9]|cannot" "$O"/*
