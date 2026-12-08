#!/bin/sh
# refilltest.sh <client> <label> <out dir>
#
# TEST ONLY (CI branch ci-refill-sleep). Runs the instrumented client offline
# with small random packets and prints what each cruncher recorded between
# packets (swap.txt). Nothing is fetched from or sent to distributed.net.
#
# Environment:
#   KEYS     keys per random packet (default 50331648)
#   PACKETS  packets per run (default 12)
#   NUMCPU   crunchers (default 2)
#   WRAP     command put in front of the client (e.g. unshare -rn)
#   COMPANION  second file the client needs next to it (dnetc.exe for dnetc.com)

CLIENT=$1
LABEL=$2
OUT=$3
KEYS=${KEYS:-50331648}
PACKETS=${PACKETS:-12}
NUMCPU=${NUMCPU:-2}
BIN=`basename "$CLIENT"`
WINDOWS=
case `uname -s` in
  MINGW*|MSYS*|CYGWIN*) WINDOWS=1 ;;
esac

# one <name> <stop after seconds> <client arguments> [VAR=value ...]
one()
{
  name=$1
  secs=$2
  args=$3
  shift 3
  d="$OUT/$LABEL-$name"
  rm -rf "$d"
  mkdir -p "$d"
  cp "$CLIENT" "$d/"
  if [ -n "$COMPANION" ]; then cp "$COMPANION" "$d/"; fi
  echo
  echo "#### $LABEL $name: env DBG_PACKET_KEYS=$KEYS $* ./$BIN -runoffline -nodisk -numcpu $NUMCPU $args"
  (
    cd "$d" || exit 1
    # the exit flag file stops the client if it does not stop by itself.
    # The time counts from the moment the crunchers run (swap.txt appears):
    # the start-up benchmark takes long on some targets.
    (
      n=0
      while [ ! -f swap.txt ] && [ $n -lt 600 ]; do sleep 1; n=`expr $n + 1`; done
      sleep $secs
      : > exitdnet.now
    ) > /dev/null 2>&1 &
    stopper=$!
    env DBG_PACKET_KEYS=$KEYS "$@" $WRAP ./$BIN -runoffline -nodisk -numcpu $NUMCPU -l client.log $args < /dev/null > out.txt 2>&1
    echo "#### exit code $?"
    if [ -n "$WINDOWS" ]; then
      # dnetc.com can return while dnetc.exe still runs: wait for dnetc.exe,
      # the stop timer is still armed
      n=0
      while tasklist //FI "IMAGENAME eq dnetc.exe" 2>/dev/null | grep -qi "dnetc.exe" && [ $n -lt 400 ]; do sleep 1; n=`expr $n + 1`; done
      if tasklist //FI "IMAGENAME eq dnetc.exe" 2>/dev/null | grep -qi "dnetc.exe"; then
        echo "#### dnetc.exe still running after $n s, killed"
        taskkill //F //IM dnetc.exe > /dev/null 2>&1
        sleep 2
      else
        echo "#### dnetc.exe ended $n s after dnetc.com returned"
      fi
    fi
    kill $stopper 2>/dev/null
    tr '\r' '\n' < client.log 2>/dev/null | grep -c "Completed" | sed 's/^/#### packets completed (client.log): /'
    tr '\r' '\n' < client.log 2>/dev/null | grep -E "cruncher|Shutdown|rror|processor" | head -12
    grep "DIAG" out.txt 2>/dev/null
    echo "#### swap.txt:"
    cat swap.txt 2>/dev/null
    echo "#### summary:"
    awk '
      /^calibration/ { print "  " $0 }
      /next packet/ {
        n++; ms = $5 + 0
        for (i = 1; i <= NF; i++) {
          if ($i == "slot" && $(i-1) == "empty") lk = $(i+1) + 0
          if ($i == "sleeps") sl = $(i+1) + 0
        }
        if (n == 1 || ms < min) min = ms
        if (ms > max) max = ms
        sum += ms
        if (lk > maxlooks) maxlooks = lk
        longs += sl
        if (lk > 0) seen++
      }
      /no packet for/ { nowork = $0 }
      END {
        if (n) printf "  swaps %d: next packet after min %.1f avg %.1f max %.1f ms; empty slot seen in %d swaps, most looks %d; one-second sleeps in all %d\n", n, min, sum / n, max, seen, maxlooks, longs
        if (nowork != "") print "  last no-work line: " nowork
      }' swap.txt 2>/dev/null
  )
}

echo "######## $LABEL: `uname -a 2>/dev/null`"
one patched 240 "-n $PACKETS"
one old 240 "-n $PACKETS" DBG_OLD=1
one slowswap 240 "-n 5" DBG_SLOW_SWAP_MS=2500
one nowork 25 "" DBG_NOWORK_AFTER=$NUMCPU
one nowork-old 25 "" DBG_NOWORK_AFTER=$NUMCPU DBG_OLD=1
exit 0
