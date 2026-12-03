muladd_probe 4 - a two-minute test for Apple Silicon GPUs
=========================================================

What it is for
--------------
The last probe showed that writing some of the RC5-72 kernels' adds as multiply-adds makes the M5 Ultra
2 to 5% faster on the 1- and 2-pipe kernels and a Mac mini M6 about 15% faster on its fastest kernel,
while M1, M1 Max and M3 Ultra get slower. This probe uses the kernels as they are now proposed for the
client and tries several patterns: which adds become multiply-adds, and the ROUND1 optimisation on and
off. The answer decides whether Apple M5 and later get the multiply-add path, in which kernels, and
whether the ROUND1 setting for Apple is right.

It runs the RC5-72 kernels on fixed test keys only. It needs no network, writes no files and does no
project work. Besides the timings it prints the Mac model, the macOS version, the GPU's compute-unit
count and what the GPU driver reports about each compiled kernel, so that results from different Macs
can be told apart.

What you need
-------------
A Mac with Apple Silicon and the command line tools (xcode-select --install, if "cc" is not there).
Most useful: an M5 or M6 Mac. One run on an M1-M4 Mac is useful as a comparison.

How to run it
-------------
In Terminal, in this folder:

  cc -O2 -o muladd_probe muladd_probe.c -framework OpenCL
  ./muladd_probe | tee result1.txt
  ./muladd_probe | tee result2.txt      (optional, if you have time)

Each run takes about two minutes; a second run shows whether the numbers repeat. After its checks it
prints the expected time and then a line every 30 rounds, so you can see it is working. Please leave
the Mac otherwise idle while it runs, and on a laptop have it plugged in.

What to send back
-----------------
result1.txt (and result2.txt if you made a second run), complete, and the Mac model with its GPU core
count (for example "Mac Studio M5 Ultra, 80-core GPU").

If the compile prints warnings or an error, or the program stops early, please send that text too.

If you use an AI coding assistant, AGENT_HANDOFF.md tells it exactly what to do.

How to read the result
----------------------
The table at the end lists, for the 1-, 2- and 4-pipe kernels:

  current       the kernel as the client would run it on your Mac
  all (ADD2)    every two-input add as a multiply-add
  all + ADD3    the same plus one more add per key-schedule step on odd steps
  enc only      only the adds of the encryption rounds
  t only        only one of the two adds of each key-schedule step
  L only        only the other one
  enc + t       the encryption adds and the "t" add

For the 2- and 4-pipe kernels each pattern appears twice: "r1 on" (the ROUND1 optimisation on, as now)
and "r1 off".

"vs current" is how much faster (+) or slower (-) a variant is than "current" with r1 on.
"1-pipe current again" is the same code built twice; its figure shows the noise of the measurement.
