check3 - run small OpenCL kernels on the GPU and check every result

What it does
  Builds probe.cl (15 small kernels: constant and variable 32-bit shifts and rotates) on every OpenCL GPU, runs
  each kernel on 1,048,576 items and compares every result with the same computation done on the CPU. Each GPU is
  checked three times: with the build option the dnetc client uses (-cl-std=CL1.1), with -cl-opt-disable added,
  and with no options. For a kernel with wrong results it prints the first three items (input, GPU result,
  expected result). No network access, no installation. OpenCL is loaded at run time.

Windows on Snapdragon (ARM64), Qualcomm Device Cloud
  Unzip check3-win-arm64.zip and run check3-win-arm64\run.cmd. The output goes to C:\Temp\QDC_Logs\check3.

Linux ARM64 (Qualcomm Device Cloud board, e.g. Dragonwing IQ-9075)
  Unzip check3-qdc-linux-arm64.zip and run:   sh run.sh
  The output goes to /qdc/logs/check3 (or a logs folder next to run.sh).

Output: 00-system.txt (OS and driver files) and 10-check3.txt (the check). Exit code 0 = all results correct,
1 = some results wrong, 2 = no OpenCL, no GPU or an OpenCL error.

OpenCL C reduces shift amounts modulo 32 for 32-bit values (x >> 35u equals x >> 3u), so every kernel has exactly
one correct result per item.
