#!/bin/sh
# usage: sh ci-run.sh before|after <client> [more client options, one run each]
name=$1
mkdir -p "logs/$name"
cp "$2" "logs/$name/dnetc"
cd "logs/$name"
shift 2
printf '[logging]\nlog-file=dnetc.log\nlog-file-type=no limit\n' > dnetc.ini
for a in -cpuinfo "$@"
do
  ./dnetc $a < /dev/null > /dev/null || echo "$a: exit code $?"
done
rm -f dnetc
echo "===== $name"
cat dnetc.log
grep "clock speed" dnetc.log
