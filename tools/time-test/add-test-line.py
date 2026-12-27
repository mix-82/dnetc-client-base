# TEST ONLY: at the second packet, put the session time 2.5 packets below the limit given in TIME_LIMIT.
p = 'common/clicdata.cpp'
b = open(p, 'rb').read()
a = b"  conInfo->BlocksDone++;\n"
t = b'  if (conInfo->BlocksDone == 1 && getenv("TIME_LIMIT")) conInfo->TimeDone.tv_sec = strtoul(getenv("TIME_LIMIT"), NULL, 10) - (5 * addtime->tv_sec) / 2; /* TEST ONLY */\n'
b = b.replace(b"\r\n", b"\n")
assert b.count(a) == 1
open(p, 'wb').write(b.replace(a, t + a))
