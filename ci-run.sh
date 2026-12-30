#!/bin/sh
# usage: sh ci-run.sh before|after <client>
mkdir -p "logs/$1"
cp "$2" "logs/$1/dnetc"
cd "logs/$1"
printf '[logging]\nlog-file=dnetc.log\nlog-file-type=no limit\n' > dnetc.ini
./dnetc -cpuinfo < /dev/null > /dev/null
rm -f dnetc
echo "===== $1"
cat dnetc.log
grep "clock speed" dnetc.log
