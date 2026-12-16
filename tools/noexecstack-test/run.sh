#!/bin/sh
# TEST ONLY. Builds the client twice for one target, from the plain source and
# with -Wl,-z,noexecstack added to the target's TARGET_LDFLAGS in configure.
# Shows the stack flag of both binaries and runs "dnetc -test" on both.
#
# usage: run.sh <configure target> <make> <out dir> [uClibc tool prefix]
target=$1
make=$2
out=$3
prefix=$4
src=`pwd`
mkdir -p "$out"
out=`cd "$out" && pwd`
bad=0

for v in plain flag; do
  dir="$src/../nx-$v"
  rm -rf "$dir"
  mkdir "$dir"
  cp -R "$src/." "$dir"
  cd "$dir" || exit 1

  if [ -n "$prefix" ]; then
    sed "s#^\( *cross_prefix=\).*#\1\"$prefix\"#" configure > configure.new
    cat configure.new > configure
  fi
  if [ $v = flag ]; then
    label=$target
    case $target in
      freebsd*) label="freebsd*" ;;
    esac
    awk -v label="    *$label" '
      index($0, label) == 1 { c = substr($0, length(label) + 1, 1); if (c == ")" || c == "*") inblock = 1 }
      inblock && /^ *TARGET_LDFLAGS=".*"$/ { sub(/"$/, " -Wl,-z,noexecstack\""); inblock = 0; n++ }
      { print }
      END { if (n != 1) exit 1 }' configure > configure.new || { echo "configure edit failed"; exit 1; }
    diff configure configure.new
    cat configure.new > configure
  fi

  SHELL=/bin/sh ./configure $target > "$out/$v-build.log" 2>&1
  $make -j4 ISPC="${CI_ISPC:-ispc}" >> "$out/$v-build.log" 2>&1
  if [ ! -x ./dnetc ]; then
    echo "$target $v: BUILD FAILED"
    tail -30 "$out/$v-build.log"
    bad=1
    cd "$src"
    continue
  fi
  grep "^LDFLAGS" Makefile
  grep -i "executable stack" "$out/$v-build.log"

  mkdir run
  cp dnetc run/
  cd run
  printf '[logging]\nlog-file=dnetc.log\nlog-file-type="no limit"\n' > dnetc.ini
  readelf -lW dnetc > "$out/$v-readelf.txt" 2>&1
  ./dnetc -test > "$out/$v-console.txt" 2>&1 < /dev/null
  rc=$?
  cp dnetc.log "$out/$v-dnetc.log"
  stack=`awk '/GNU_STACK/ { print $(NF-1) }' "$out/$v-readelf.txt"`
  cores=`grep -c "using core #" dnetc.log`
  pass=`grep -c "32/32 Tests Passed" dnetc.log`
  echo "RESULT $target $v: stack=${stack:-none} -test exit=$rc cores=$cores passed=$pass"
  if [ $rc != 0 ] || [ $cores = 0 ] || [ $cores != $pass ]; then
    bad=1
  fi
  if [ $v = flag ] && [ "$stack" != RW ]; then
    bad=1
  fi
  cd "$src"
done
exit $bad
