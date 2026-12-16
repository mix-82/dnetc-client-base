#!/bin/sh
# TEST ONLY. Run from the directory that holds the two source trees:
#   before/  dcti master
#   after/   the asm-core-warnings branch
#
# run.sh build <configure target> <make>   build both trees, unmodified
# run.sh compare                           stack flag and warnings of both builds
# run.sh run <option>                      run the branch's client with that option
# run.sh check                             every core passed -test and -stress
top=`pwd`
mkdir -p ci-out

case $1 in
  build)
    for v in before after; do
      cd "$top/$v" || exit 1
      log="$top/ci-out/${v}_build.log"
      if [ "$2" = linux-x86 ]; then
        # 32-bit client on a 64-bit system
        SHELL=/bin/sh setarch i686 ./configure $2 > "$log" 2>&1
        $3 -j4 LD="gcc -m32 -lstdc++" >> "$log" 2>&1
      else
        SHELL=/bin/sh ./configure $2 > "$log" 2>&1
        $3 -j4 ISPC="${CI_ISPC:-ispc}" >> "$log" 2>&1
      fi
      if [ ! -x dnetc ]; then
        tail -40 "$log"
        exit 1
      fi
      echo "$v: built"
    done
    ;;
  compare)
    rc=0
    for v in before after; do
      readelf -lW $v/dnetc > ci-out/${v}_readelf.txt
      flag=`awk '/GNU_STACK/ { print $(NF-1) }' ci-out/${v}_readelf.txt`
      echo "$v: stack $flag, `grep -ci 'warning:' ci-out/${v}_build.log` warnings, `grep -cE 'r72-(go2c|go2d|kbe|snjl)\.asm:.*warning' ci-out/${v}_build.log` from the four masked cores"
      want=RW
      if [ $v = before ]; then
        want=RWE
      fi
      [ "$flag" = $want ] || rc=1
    done
    exit $rc
    ;;
  run)
    mkdir -p run
    cp after/dnetc run/
    cd run
    printf '[logging]\nlog-file=dnetc.log\nlog-file-type="no limit"\n' > dnetc.ini
    ./dnetc $2 < /dev/null
    rc=$?
    cp dnetc.log "$top/ci-out/dnetc.log"
    exit $rc
    ;;
  check)
    # dnetc exits 0 even when a core fails, so count the lines in its log
    log=ci-out/dnetc.log
    cores=`grep -c 'using core' $log`
    cores=`expr $cores / 2`
    test=`grep -c '32/32 Tests Passed' $log`
    stress=`grep -c 'Stress-test [1-4] passed' $log`
    echo "$cores cores, $test passed -test, $stress of `expr $cores \* 4` stress-tests passed"
    [ $cores -gt 0 ] && [ $test -eq $cores ] && [ $stress -eq `expr $cores \* 4` ]
    ;;
esac
