#!/bin/bash
# unit.sh <test>: runs a test that needs no KOReader window
D=$(cd "$(dirname "$0")" && pwd); cd "${KOREADER:-$HOME/koreader-emu/app/lib/koreader}"; timeout 60 ./luajit "$D/$1.lua" "${SOURCE:-$D/..}" "${@:2}"
