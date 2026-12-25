#!/bin/sh
# Measures the work of the app while a finger moves the map, pulls the sheet, scrolls and changes pages. Needs a profile build:
# flutter build linux --profile
export KIND=profile YFGO_TIMES=1 LINES_OF_LOG=60
pull="drag:195,654,195,300;wait:1;drag:195,430,195,60;wait:1;drag:195,30,195,430;wait:1;drag:195,430,195,740"
pan="drag:100,300,300,150;drag:300,150,100,300;drag:100,300,300,150;drag:300,150,100,300"
CLICKS="key:F8;$pan;wait:1;key:F9;key:F8;$pull;wait:1;key:F9;key:F8;wait:3;key:F9;key:F8;125,813;195,813;272,813;345,813;50,813;key:F9" \
  "$(dirname "$0")/try.sh" "${1:-/tmp/smooth.png}" 390x844 "${2:-8}" | grep FRAMES | paste -d' ' - - - - | tr '\n' ' ' |
  sed 's/FRAMES/\nmap: FRAMES/; s/ FRAMES/\nsheet: FRAMES/; s/ FRAMES/\nrest: FRAMES/; s/ FRAMES/\npages: FRAMES/'
echo
