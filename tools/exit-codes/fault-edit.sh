#!/bin/sh
# fault-edit.sh <broken|coresfail>: break this source tree on purpose, for the
# exit code tests. Uses perl so that it works the same on Linux, macOS and Git Bash.
#   broken     one RC5-72 test vector wrong (-test fails) and stress test 1
#              inverted (-stress fails)
#   coresfail  ClientMain() takes the "Unable to initialize cores." branch
set -e
case $1 in
  broken)
    perl -pi -e 's/0x562D285A/0x562D285B/ if $. == 28' common/selftest.cpp
    perl -pi -e 'if (!$d && s/resultcode != RESULT_FOUND/resultcode == RESULT_FOUND/) { $d = 1 }' rc5-72/stress.cpp
    grep -c 0x562D285B common/selftest.cpp
    grep -n 'resultcode == RESULT_FOUND' rc5-72/stress.cpp | head -1
    ;;
  coresfail)
    perl -pi -e 's/InitializeCoreTable\( &\(client->coretypes\[0\]\) \) == 0/InitializeCoreTable( &(client->coretypes[0]) ) != 0/' common/client.cpp
    grep -n 'InitializeCoreTable( &(client->coretypes\[0\]) ) != 0' common/client.cpp
    ;;
  *)
    echo "usage: $0 broken|coresfail"; exit 2
    ;;
esac
