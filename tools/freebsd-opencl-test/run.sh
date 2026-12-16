#!/bin/sh
# TEST ONLY. run.sh master|flag: build that tree and report what happened.
# The step passes either way, read the RESULT line.
mkdir -p ci-out
log="`pwd`/ci-out/$1_build.log"
cd $1 || exit 1
SHELL=/bin/sh ./configure freebsd-amd64-opencl > "$log" 2>&1
gmake -k -j4 >> "$log" 2>&1
echo "gmake exit $?"
grep '^CCFLAGS' Makefile
grep 'error:' "$log"
tail -15 "$log"
echo "errors: `grep -c 'error:' "$log"`, about register: `grep 'error:' "$log" | grep -c "'register'"`"
if [ -x dnetc ]; then
  echo "RESULT $1: client built"
  ls -l dnetc
else
  echo "RESULT $1: no client"
fi
