#!/bin/sh
# usage: sh ci-run.sh before|after <client> [wrapper]
mkdir -p "logs/$1"
cp "$2" "logs/$1/dnetc"
cd "logs/$1"
printf '[logging]\nlog-file=dnetc.log\nlog-file-type=no limit\n' > dnetc.ini
./dnetc -cpuinfo < /dev/null > /dev/null
./dnetc -numcpu 1 -h 0:01 < /dev/null > /dev/null || true
rm -f dnetc
echo "===== $1"
cat dnetc.log
grep -q "processor type detection" dnetc.log
