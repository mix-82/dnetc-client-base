muladd_probe - a one-minute test for Apple Silicon GPUs
=======================================================

What it is for
--------------
On NVIDIA's RTX 50 cards the distributed.net RC5-72 OpenCL kernels got 4 to 8% faster when their
two-input adds were written as multiply-adds by a 1 the compiler cannot see through. Apple's GPUs have
an integer multiply-add instruction too, so the same change might help there, do nothing, or hurt.
Nobody knows until it is run on the hardware. This program measures it.

It runs the RC5-72 kernels on fixed test keys only. It needs no network, writes no files and does no
project work.

What you need
-------------
A Mac with Apple Silicon and the command line tools (xcode-select --install, if "cc" is not there).

How to run it
-------------
In Terminal, in this folder:

  cc -O2 -o muladd_probe muladd_probe.c -framework OpenCL
  ./muladd_probe | tee result1.txt
  ./muladd_probe | tee result2.txt

Each run takes about a minute. After its checks it prints the expected time and then a line every 30
rounds, so you can see it is working. Please leave the Mac otherwise idle while it runs, and on a
laptop have it plugged in.

What to send back
-----------------
result1.txt and result2.txt, complete, and the Mac model (for example "MacBook Air M1, 2020").

If the compile prints warnings or an error, or the program stops early, please send that text too.

How to read the result
----------------------
The table at the end lists, for the 1-, 2- and 4-pipe kernels:

  current            today's kernel
  muladd             the changed kernel, as it would go into the client
  muladd (arg)       the same change with the 1 passed in differently        (diagnostic)
  muladd (buf)       the same change with the 1 passed in differently        (diagnostic)
  muladd enc (arg)   the change applied to the encryption rounds only        (about 22 adds per key)
  muladd t (arg)     the change applied to one add of the key schedule only  (about 74 adds per key)
  mask16             2- and 4-pipe only: today's kernel with the rotate amount masked as a 16-bit value

"vs current" is how much faster (+) or slower (-) a variant is than today's kernel.
"1-pipe current again" is the same code built twice; its figure shows the noise of the measurement.
