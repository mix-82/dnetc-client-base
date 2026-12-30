#!/bin/sh
# usage: sh ci-run.sh before|after <client> [wrapper]
mkdir -p "logs/$1"
cp "$2" "logs/$1/dnetc"
cd "logs/$1"
printf '[logging]\nlog-file=dnetc.log\nlog-file-type=no limit\n' > dnetc.ini
for a in -cpuinfo -test -stress
do
  ./dnetc $a < /dev/null > /dev/null || exit 1
done
./dnetc -numcpu 1 -h 0:01 < /dev/null > /dev/null || true
rm -f dnetc
echo "===== $1"
cat dnetc.log
grep -q "processor type detection" dnetc.log
