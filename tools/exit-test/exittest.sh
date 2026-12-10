#!/bin/sh
# exittest.sh: run the client's -test and -stress cases and record the exit
# code of each one.
#
#   exittest.sh <client binary> <label> [output dir]
#
# Every case runs in its own empty directory with its own copy of the client
# and a dnetc.ini that sets an id and turns on the client's log file. Only
# -test and -stress are used; nothing is fetched from or sent to
# distributed.net.
#
# Environment switches:
#   ONLY=broken   the three cases for a client built with a wrong test vector
#                 and a broken stress check (see broken-edit.sh)
#   SIDE=master   the client is unchanged master: every case is expected to
#                 exit with 0
#   NODEVICE=1    the client has no OpenCL or CUDA device: every case is
#                 expected to exit with 11
#   STRESS=0      leave out "-stress rc5-72 0", which takes about 40 seconds
#                 on a fast PC (use under emulation)
#   STOP=signal   stop a running client with SIGTERM (default, Unix)
#   STOP=shutdown stop it with "<client> -shutdown" from a second instance
#                 (Windows; acts on every client of this user, so only use it
#                 on a throw-away machine)
#   WRAP="..."    command prefix for every client start, e.g.
#                 "env LD_PRELOAD=..."
#   EXE=.com      suffix of the client's file name (Windows)
#   COMPANION=f   a second file copied beside the client in every case
#                 (Windows: dnetc.exe when the client under test is dnetc.com)
#   CMDCODE=1     Windows: start the client through cmd.exe (cmdcode.cmd) and
#                 record the exit code cmd.exe sees. The code this shell sees
#                 goes into a fifth column.
#   KILLALL="..." extra command run after a hung case has been stopped, e.g.
#                 "taskkill //F //IM dnetc.exe" on Windows
#   CAP=600       seconds after which a case that has not finished is stopped
#                 and recorded as "hung"

BIN=$1
LABEL=$2
OUT=${3:-./exittest-results}
[ -n "$BIN" ] && [ -n "$LABEL" ] || { echo "usage: $0 <client> <label> [outdir]"; exit 2; }
[ -f "$BIN" ] || { echo "no such file: $BIN"; exit 2; }

STOP=${STOP:-signal}
CAP=${CAP:-600}
EXE=${EXE:-}
NAME=dnetc$EXE

mkdir -p "$OUT" || exit 2
OUT=$(cd "$OUT" && pwd)
BIN=$(cd "$(dirname "$BIN")" && pwd)/$(basename "$BIN")
TOOLS=$(cd "$(dirname "$0")" && pwd)
if [ -n "$COMPANION" ]
then
  [ -f "$COMPANION" ] || { echo "no such file: $COMPANION"; exit 2; }
  COMPANION=$(cd "$(dirname "$COMPANION")" && pwd)/$(basename "$COMPANION")
fi
WORK=$OUT/work-$LABEL
RES=$OUT/$LABEL.tsv
rm -rf "$WORK"
mkdir -p "$WORK" || exit 2
if [ "$CMDCODE" = 1 ]
then
  printf 'case\texpected\texit\tlast line of the client log\texit seen by sh\n' > "$RES"
else
  printf 'case\texpected\texit\tlast line of the client log\n' > "$RES"
fi

n=0

# newdir: make an empty directory for the next case and go there
newdir()
{
  n=$((n + 1))
  D=$WORK/$(printf '%02d' $n)
  mkdir -p "$D"
  cp "$BIN" "$D/$NAME"
  if [ -n "$COMPANION" ]
  then
    cp "$COMPANION" "$D/"
  fi
  if [ "$CMDCODE" = 1 ]
  then
    cp "$TOOLS/cmdcode.cmd" "$D/"
  fi
  cd "$D" || exit 2
  printf '[parameters]\nid=exitcode-test@example.invalid\n\n[logging]\nlog-file=dnetc.log\nlog-file-type="no limit"\n' > dnetc.ini
}

# record <case name> <expected> <exit code>: one result line
record()
{
  exp=$2
  if [ "$SIDE" = master ]
  then
    exp=0
  elif [ "$NODEVICE" = 1 ]
  then
    exp=11
  fi
  # last line of the client's own log; the screen output if it wrote no log
  src=out.txt
  if [ -s dnetc.log ]
  then
    src=dnetc.log
  fi
  last=$(tr '\r' '\n' < $src | grep -a -v '^[[:space:]]*$' | grep -a -v '^\[oclshim' | tail -1 | cut -c1-110)
  if [ "$CMDCODE" = 1 ]
  then
    # the code cmd.exe saw, if the case got that far
    shown=$3
    if [ "$3" != hung ] && [ -s code.txt ]
    then
      shown=$(tr -d '\r\n ' < code.txt)
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$exp" "$shown" "$last" "$3" >> "$RES"
    printf '%-36s expected %-8s got %-4s (sh: %s) %s\n' "$1" "$exp" "$shown" "$3" "$last"
  else
    printf '%s\t%s\t%s\t%s\n' "$1" "$exp" "$3" "$last" >> "$RES"
    printf '%-36s expected %-8s got %-4s %s\n' "$1" "$exp" "$3" "$last"
  fi
}

# start <client options...>: start the client in the background, screen
# output to out.txt. Sets pid.
start()
{
  if [ "$CMDCODE" = 1 ]
  then
    rm -f code.txt
    ( exec cmd //c cmdcode.cmd $NAME "$@" > out.txt 2>&1 < /dev/null ) &
  else
    ( exec $WRAP ./$NAME "$@" > out.txt 2>&1 < /dev/null ) &
  fi
  pid=$!
}

# finish <seconds>: wait for $pid, at most <seconds>. Sets rc to its exit
# code, or to "hung" after stopping it.
finish()
{
  t=0
  while kill -0 $pid 2>/dev/null
  do
    if [ $t -ge $1 ]
    then
      kill $pid 2>/dev/null
      if [ -n "$KILLALL" ]
      then
        $KILLALL > /dev/null 2>&1
      fi
      wait $pid 2>/dev/null
      rc=hung
      return
    fi
    sleep 1
    t=$((t + 1))
  done
  wait $pid
  rc=$?
}

# simple <case name> <expected> <client options...>
simple()
{
  cname=$1
  want=$2
  shift 2
  newdir
  start "$@"
  finish $CAP
  record "$cname" "$want" $rc
}

# stop_client: ask the running client to stop
stop_client()
{
  if [ "$STOP" = shutdown ]
  then
    # the request itself gets 30 seconds
    ( exec $WRAP ./$NAME -shutdown > stop.txt 2>&1 < /dev/null ) &
    sp=$!
    w=0
    while kill -0 $sp 2>/dev/null && [ $w -lt 30 ]
    do
      sleep 1
      w=$((w + 1))
    done
    kill $sp 2>/dev/null
  else
    kill -TERM $pid 2>/dev/null
  fi
}

# stopped <case name> <expected> <seconds> <client options...>
# start the client, wait, ask it to stop, record its exit code
stopped()
{
  cname=$1
  want=$2
  secs=$3
  shift 3
  newdir
  start "$@"
  sleep $secs
  stop_client
  finish $CAP
  record "$cname" "$want" $rc
}

echo "== $LABEL: $BIN"
echo "== client starts are prefixed with: ${WRAP:-(nothing)}"

if [ "$ONLY" = broken ]
then
  simple "broken: -test rc5-72"            10  -test rc5-72
  simple "broken: -stress rc5-72"          10  -stress rc5-72
  simple "broken: -test rc5-72 0"          10  -test rc5-72 0
  echo "results: $RES"
  exit 0
fi

simple  "-test rc5-72"                      0   -test rc5-72
simple  "-test rc5-72 0"                    0   -test rc5-72 0
if [ "$STRESS" != 0 ]
then
  simple "-stress rc5-72 0"                 0   -stress rc5-72 0
fi
# a stopped test counts as a failed one
stopped "-stress rc5-72, stopped after 3 s" 10  3 -stress rc5-72
stopped "-test rc5-72, stopped after 1 s"   "10 or 0" 1 -test rc5-72

echo "results: $RES"
