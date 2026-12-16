#!/bin/sh
# TEST ONLY. Run from the directory that holds the two source trees:
#   before/  dcti master
#   after/   the noexecstack branch
#
# run.sh build <configure target> <make>   build both trees, unmodified
# run.sh stack before|after                show the stack flag of the client
# run.sh test before|after                 run "dnetc -test"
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
      echo "$v: built, `grep '^LDFLAGS' Makefile`"
    done
    ;;
  stack)
    readelf -lW $2/dnetc > ci-out/$2_readelf.txt
    cat ci-out/$2_readelf.txt
    flag=`awk '/GNU_STACK/ { print $(NF-1) }' ci-out/$2_readelf.txt`
    want=RW
    if [ $2 = before ]; then
      want=RWE
    fi
    [ "$flag" = $want ]
    ;;
  test)
    rm -rf run-$2
    mkdir run-$2
    cp $2/dnetc run-$2/
    cd run-$2
    printf '[logging]\nlog-file=dnetc.log\nlog-file-type="no limit"\n' > dnetc.ini
    ./dnetc -test < /dev/null
    rc=$?
    cp dnetc.log "$top/ci-out/$2_dnetc.log"
    exit $rc
    ;;
esac
