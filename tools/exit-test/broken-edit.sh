#!/bin/sh
# broken-edit.sh: break this source tree on purpose, for the exit code tests.
# One RC5-72 test vector is made wrong (-test fails) and stress test 1 is
# inverted (-stress fails). Uses perl so that it works the same on Linux,
# macOS and Git Bash.
set -e
perl -pi -e 's/0x562D285A/0x562D285B/ if $. == 28' common/selftest.cpp
perl -pi -e 'if (!$d && s/resultcode != RESULT_FOUND/resultcode == RESULT_FOUND/) { $d = 1 }' rc5-72/stress.cpp
grep -c 0x562D285B common/selftest.cpp
grep -n 'resultcode == RESULT_FOUND' rc5-72/stress.cpp | head -1
