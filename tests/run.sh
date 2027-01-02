#!/bin/bash
# run.sh <test> [KEY=VALUE...]: runs tests/<test>.lua inside the PC emulator with the test book open.
# W and H set the screen size; every other KEY is passed on to the test.
# KOREADER: the folder of a KOReader for PCs. SOURCE: another copy of the plugin. ADD: one more book, to open with BOOK.
# COLOR=true: a colour screen, NIGHT=true: dark mode. CHAPTERS: a longer test book. COLUMNS=2: two pages side by side.
# SPEAK=de: another language. SEEN=nil: the hint about folding has not been shown yet.
export TESTS=$(cd "$(dirname "$0")" && pwd); T=$1; shift; W=1236; H=1648; BOOK=t.epub
for kv in "$@"; do export "$kv"; done
export KO_HOME=~/pageturn-run/$(echo "$T $*" | tr -c 'A-Za-z0-9\n' _); rm -rf "$KO_HOME"; mkdir -p "$KO_HOME"/{plugins,patches,out,books}
export PLUGIN=$KO_HOME/plugins/pageturn.koplugin SHOTS=$KO_HOME/out
mkdir "$PLUGIN"; cp -r "${SOURCE:-$TESTS/..}"/{*.lua,l10n} "$PLUGIN/"
python3 "$TESTS/book.py" "$KO_HOME/books/t.epub" $CHAPTERS; cp "$TESTS/$T.lua" "$KO_HOME/patches/2-test.lua"
echo "return { [\"home_dir\"]=\"$KO_HOME/books\", [\"quickstart_shown_version\"]=999999999999, [\"color_rendering\"]=${COLOR:-false}, [\"language\"]=\"${SPEAK:-en}\", [\"pageturn_fold_seen\"]=${SEEN:-true}, [\"night_mode\"]=${NIGHT:-false}, [\"cre_header_status_line\"]=false, [\"copt_visible_pages\"]=${COLUMNS:-1} }" > "$KO_HOME/settings.reader.lua"
[ -z "$ADD" ] || cp "$ADD" "$KO_HOME/books/"
cd "${KOREADER:-$HOME/koreader-emu/app/lib/koreader}"
for f in "$PLUGIN"/*.lua "$TESTS/$T.lua"; do ./luajit -bl "$f" >/dev/null || exit 1; done
KO_MULTIUSER=1 SDL_VIDEODRIVER=offscreen SDL_VIDEO_DRIVER=offscreen EMULATE_READER_W=$W EMULATE_READER_H=$H timeout 180 ./luajit reader.lua "$KO_HOME/books/${BOOK:-t.epub}" > "$KO_HOME/log.txt" 2>&1 < /dev/null
rc=$?; pkill -9 -f "reader.lua $KO_HOME/books/" # KOReader's helpers can outlive it, and they add up
echo "== $T $* rc=$rc"; grep -aE "^(PASS|FAIL|NOTE|DONE)" "$KO_HOME/log.txt"
[ $rc = 0 ] || grep -aiE "error|traceback" -A10 "$KO_HOME/log.txt" | tail -25
exit $rc
