#!/bin/bash
# TrueOut verification helpers. Run from the project folder: bash scripts/verify.sh <command>
#   log            live TrueOut engine log (start/stop, rates, streams, permission, sleep/wake)
#   tones          write test signals to /tmp/trueout-*.wav
#   play <name>    play one: sine1k | pink | bass
#   perf [secs]    average CPU and memory of TrueOut and coreaudiod while audio plays
#   devices        list output devices (names usable with: say -a "<name>")
#   other <name>   speak through a device that is NOT the system output
#   overloads      HAL overload/glitch messages from the last 10 minutes
#   permission     reset TrueOut's system-audio permission (re-prompts on next start)
set -uo pipefail
cmd="${1:-help}"

to_secs() { awk -F: '{ if (NF==3) print $1*3600+$2*60+$3; else print $1*60+$2 }'; }
cpu_time() { ps -o time= -p "$1" | tr -d ' ' | to_secs; }

case "$cmd" in
  log)
    log stream --style compact --level info --predicate 'subsystem == "io.github.notmnky.trueout"' ;;

  tones)
    /usr/bin/python3 - <<'PY'
import math, random, struct, wave
SR = 48000
def write(name, secs, fn):
    w = wave.open(f"/tmp/trueout-{name}.wav", "wb")
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(SR)
    frames = bytearray()
    for i in range(SR * secs):
        v = max(-1.0, min(1.0, fn(i)))
        s = int(v * 32767)
        frames += struct.pack("<hh", s, s)
    w.writeframes(bytes(frames)); w.close()
    print(f"/tmp/trueout-{name}.wav")
amp = 10 ** (-12 / 20)
write("sine1k", 30, lambda i: amp * math.sin(2 * math.pi * 1000 * i / SR))
write("bass", 20, lambda i: amp * math.sin(2 * math.pi * 60 * i / SR))
b = [0.0] * 7
def pink(_):   # Paul Kellet's filter, about -14 dBFS
    w = random.uniform(-1, 1)
    b[0] = 0.99886*b[0] + w*0.0555179; b[1] = 0.99332*b[1] + w*0.0750759
    b[2] = 0.96900*b[2] + w*0.1538520; b[3] = 0.86650*b[3] + w*0.3104856
    b[4] = 0.55000*b[4] + w*0.5329522; b[5] = -0.7616*b[5] - w*0.0168980
    o = sum(b[:6]) + b[6] + w*0.5362; b[6] = w*0.115926
    return o * 0.05
write("pink", 30, pink)
PY
    ;;

  play)
    f="/tmp/trueout-${2:-pink}.wav"
    [ -f "$f" ] || { echo "run: bash scripts/verify.sh tones"; exit 1; }
    afplay "$f" ;;

  perf)
    N="${2:-60}"
    P=$(pgrep -x TrueOut) || { echo "TrueOut isn't running"; exit 1; }
    C=$(pgrep -x coreaudiod | head -1)
    a0=$(cpu_time "$P"); c0=$(cpu_time "$C")
    echo "sampling ${N}s: keep audio playing and the TrueOut panel closed"
    sleep "$N"
    a1=$(cpu_time "$P"); c1=$(cpu_time "$C")
    awk -v a0="$a0" -v a1="$a1" -v c0="$c0" -v c1="$c1" -v n="$N" 'BEGIN {
      printf "TrueOut      CPU %5.2f%%   (target < 1%%, %% of one core)\n", (a1-a0)/n*100
      printf "coreaudiod   CPU %5.2f%%   (compare with TrueOut OFF; the tap and drift compensation run here)\n", (c1-c0)/n*100 }'
    vmmap --summary "$P" 2>/dev/null | grep -m1 "Physical footprint:" | sed 's/^/TrueOut      /;s/$/   (= Activity Monitor "Memory"; target < 40 MB)/'
    ps -o rss= -p "$P" | awk '{ printf "TrueOut      RSS %.1f MB\n", $1/1024 }' ;;

  devices)
    say -a '?' ;;

  other)
    [ -n "${2:-}" ] || { echo 'usage: bash scripts/verify.sh other "MacBook Pro Speakers"'; exit 1; }
    say -a "$2" "This should come out of $2." ;;

  overloads)
    log show --last 10m --style compact \
      --predicate 'process == "coreaudiod" AND (eventMessage CONTAINS[c] "overload" OR eventMessage CONTAINS[c] "glitch")' ;;

  permission)
    tccutil reset AudioCapture io.github.notmnky.trueout ;;

  *) sed -n '2,11p' "$0" ;;
esac
