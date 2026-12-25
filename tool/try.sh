#!/bin/sh
# Runs the app on the test region without a screen and takes a picture: tool/try.sh OUT.png [WIDTHxHEIGHT] [SECONDS]
# Needs xvfb, imagemagick and a build (flutter build linux --debug). Clicks can follow in CLICKS="x,y;x,y;type:words;key:F9;shot:FILE.png;in:3;out:3" (in and out: turns of the wheel).
out=$1 size=${2:-390x844} wait=${3:-6} kind=${KIND:-debug}
export YFGO_DIR=${YFGO_DIR:-$(mktemp -d)} YFGO_FAKE=${YFGO_FAKE-1} YFGO_AT=${YFGO_AT-28.6315,77.2167} YFGO_SIZE=$size
xvfb-run -a -s "-screen 0 ${size}x24" sh -c '
  build/linux/x64/'"$kind"'/bundle/yfgo $OPEN > /tmp/yfgo-run.log 2>&1 &
  app=$!
  sleep '"$wait"'
  IFS=";"
  for c in $CLICKS; do
    case $c in
      type:*) xdotool type "${c#type:}" ;;
      key:*) xdotool key "${c#key:}" ;;
      out:*) xdotool mousemove 195 250; xdotool click --repeat ${c#out:} --delay 40 5; sleep 0.5 ;;
      in:*) xdotool mousemove 195 250; xdotool click --repeat ${c#in:} --delay 40 4; sleep 0.5 ;;
      wait:*) sleep "${c#wait:}" ;;
      shot:*) import -window root "${c#shot:}" ;;
      hold:*) set -- $(echo "${c#hold:}" | tr "," "\n"); x=$(echo ${c#hold:} | cut -d, -f1) y=$(echo ${c#hold:} | cut -d, -f2) a=$(echo ${c#hold:} | cut -d, -f3) b=$(echo ${c#hold:} | cut -d, -f4)
        xdotool mousemove $x $y mousedown 1; sleep 0.7; i=0; while [ $i -lt 10 ]; do i=$((i+1)); xdotool mousemove $((x+(a-x)*i/10)) $((y+(b-y)*i/10)); sleep 0.02; done; xdotool mouseup 1; sleep 0.6 ;;
      drag:*) set -- $(echo "${c#drag:}" | tr "," "\n"); x=$(echo ${c#drag:} | cut -d, -f1) y=$(echo ${c#drag:} | cut -d, -f2) a=$(echo ${c#drag:} | cut -d, -f3) b=$(echo ${c#drag:} | cut -d, -f4)
        xdotool mousemove $x $y mousedown 1; i=0; while [ $i -lt 10 ]; do i=$((i+1)); xdotool mousemove $((x+(a-x)*i/10)) $((y+(b-y)*i/10)); sleep 0.02; done; xdotool mouseup 1; sleep 0.6 ;;
      *) xdotool mousemove ${c%,*} ${c#*,} click 1; sleep 0.8 ;;
    esac
  done
  import -window root '"$out"'
  kill $app'
grep -vE "^$|libEGL|MESA" /tmp/yfgo-run.log | head -${LINES_OF_LOG:-25}
