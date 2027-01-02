#!/bin/bash
# suite.sh: everything to run before a release, as many at once as JOBS says. One run per test, and one more only where the plugin
# has other code for it: two columns, right to left, dark mode, PDFs and comics.
D=$(cd "$(dirname "$0")" && pwd); O=$(mktemp -d); L="COLUMNS=2 W=1648 H=1236"; export D O; SECONDS=0
one() { s=$SECONDS; n=$(echo "$*" | tr -c 'A-Za-z0-9\n' _); bash "$D/run.sh" $* > "$O/$n" 2>&1; echo "TIME $((SECONDS - s)) s" >> "$O/$n"; }
export -f one
for u in motion pacer corner texts; do { echo "== unit $u"; bash "$D/unit.sh" $u || echo "FAIL unit $u"; } > "$O/unit_$u" 2>&1 & done; wait
# The longest first
printf '%s\n' "paged BOOK=t.pdf" "paged BOOK=t.cbz" "fold $L" "fold RTL=1" "fold BOOK=t.pdf" clean "clean NIGHT=true" "partial CHAPTERS=160" buttons \
    "rtl $L" rtl foldlook "foldlook NIGHT=true" foldlight safety "turn SEED=1" "turn SEED=1 $L" "reload CHAPTERS=160" ahead off pocketbook "touch PART=2" "hint SEEN=nil SPEAK=de" menu "menu ANIM=no" pages |
    xargs -d '\n' -P "${JOBS:-4}" -I{} bash -c 'one {}'
# These measure how well the page keeps up with the finger, so they get the computer to themselves
for t in "touch PART=1" "touch PART=1 BOOK=t.pdf"; do one $t; done
for f in "$O"/*; do echo "$(grep -am1 ^== "$f")  $(grep -a ^TIME "$f")"; grep -aE "^FAIL|cannot|rror:" "$f"; done
echo "$(cat "$O"/* | grep -ac ^PASS) passed, $(cat "$O"/* | grep -ac ^FAIL) failed, $(cat "$O"/* | grep -acE '^==.* rc=[1-9]') broke off, $SECONDS s"
! grep -qaE "^FAIL|rc=[1-9]|cannot" "$O"/*
