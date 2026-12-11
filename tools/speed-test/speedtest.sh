#!/bin/sh
# speedtest.sh <client> <label> <outdir>
#
# TEST ONLY, not for merge. Runs the client on a disk buffer of random
# packets that it made itself, and keeps the client's own log files. The
# log of the second run holds the "Projected ideal time to completion"
# lines. The public source has no network code, so nothing is fetched from
# or sent to distributed.net.
#
#   NPKT    crunchers used to make the buffer (one packet each), default 16
#   NRUN    crunchers in the measured run, default 2
#   WANT    completed packets to wait for in the measured run, default 4
#   MAXSEC  cap for the measured run in seconds, default 1500
#   KILLALL extra command to run if the client has to be killed (Windows)

BIN=$1
LABEL=$2
OUT=$3
NPKT=${NPKT:-16}
NRUN=${NRUN:-2}
WANT=${WANT:-4}
MAXSEC=${MAXSEC:-1500}

[ -n "$BIN" ] && [ -n "$LABEL" ] && [ -n "$OUT" ] || { echo "usage: speedtest.sh <client> <label> <outdir>"; exit 2; }
DIR=$(cd "$(dirname "$BIN")" && pwd)
NAME=$(basename "$BIN")
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
cd "$DIR" || exit 2

rm -f dnetc.ini dnetc.log stop.flag buff-in.* buff-out.* out1.txt out2.txt
cat > dnetc.ini <<INI
[parameters]
id=ci-test@example.invalid

[logging]
log-file=dnetc.log
log-file-type="no limit"

[buffers]
buffer-only-in-memory=no

[triggers]
exit-flag-filename=stop.flag
INI

# count <text>: lines of the client's log that contain <text>
count()
{
  if [ -f dnetc.log ]
  then
    tr -d '\r' < dnetc.log | grep -c "$1"
  else
    echo 0
  fi
}

# stop_client <seconds>: stop the client through its exit flag file and wait
# for "Shutdown complete." in its log; kill it only if that does not come
stop_client()
{
  touch stop.flag
  n=0
  while [ "$(count 'Shutdown complete')" -lt 1 ] && [ $n -lt $1 ]
  do
    sleep 1
    n=$((n+1))
  done
  if [ "$(count 'Shutdown complete')" -lt 1 ]
  then
    echo "#### the client did not stop after $1 s, killing it"
    kill -9 $pid 2>/dev/null
    $KILLALL > /dev/null 2>&1
  fi
  wait $pid 2>/dev/null
  sleep 2
  rm -f stop.flag
}

echo "#### $LABEL: make a buffer of $NPKT random packets: ./$NAME -numcpu $NPKT"
./$NAME -numcpu $NPKT > out1.txt 2>&1 < /dev/null &
pid=$!
n=0
while [ "$(count 'been started')" -lt 1 ] && [ "$(count 'Shutdown complete')" -lt 1 ] && [ $n -lt 900 ]
do
  sleep 1
  n=$((n+1))
done
sleep 5
stop_client 900
cp dnetc.log "$OUT/$LABEL-1-make-buffer.log" 2>/dev/null
tr -d '\r' < dnetc.log 2>/dev/null | grep -i "saved\|are in\|started" | tail -4
rm -f dnetc.log
ls -l buff-in.r72 2>/dev/null || { echo "#### no buff-in.r72 was written"; cat out1.txt; exit 1; }

echo "#### $LABEL: measured run: ./$NAME -numcpu $NRUN, until $WANT packets are completed or $MAXSEC s"
./$NAME -numcpu $NRUN > out2.txt 2>&1 < /dev/null &
pid=$!
t=0
while [ "$(count 'Completed')" -lt $WANT ] && [ "$(count 'Shutdown complete')" -lt 1 ] && [ $t -lt $MAXSEC ]
do
  sleep 5
  t=$((t+5))
done
stop_client 900
cp dnetc.log "$OUT/$LABEL-2-run.log" 2>/dev/null

echo "#### $LABEL: completed $(count 'Completed') packets in about $t s, projection lines: $(count 'Projected ideal')"
tr -d '\r' < dnetc.log 2>/dev/null | grep -B1 "Projected ideal" | grep -v "^--" | tail -8
[ "$(count 'Projected ideal')" -ge 1 ]
