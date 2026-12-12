V3D profiling test kit (test only)
==================================

What it tests
  A one-line change to Mesa's driver for the Raspberry Pi 4 and 5 GPU (V3D):
  report a timer resolution, so that Mesa's OpenCL accepts profiling queues.
  Today it refuses them with error -35. The change is in v3d-timer.diff.

What is in here
  mesa-stock/libRusticlOpenCL.so.1   Mesa's OpenCL library, Raspberry Pi OS source, unchanged
  mesa-timer/libRusticlOpenCL.so.1   the same source plus v3d-timer.diff
  profcheck, profcheck.c             asks for a profiling queue and prints the event times
  cts/test_profiling                 OpenCL conformance tests (Khronos), profiling
  cts/test_device_timer              OpenCL conformance tests (Khronos), device timer
  cts/test_api                       OpenCL conformance tests (Khronos); only its five queue tests are run
  run.sh                             runs everything and writes one results archive
  BUILD-INFO.txt, SHA256SUMS

How to run (64-bit Raspberry Pi OS based on Debian 13, Pi 4 or Pi 5)
  ./run.sh /path/to/dnetc

  dnetc is the OpenCL client binary used in the 22 Nov test
  (sha256 52d5eab4e54e823fbfdae23c438ed36208f2148ef0ca641b6922790fcc349e5f).
  Do not use sudo. Takes about 15 to 30 minutes. Keep the Pi otherwise idle.

  Mesa has no OpenCL image support on V3D, so the conformance tests that need
  images are skipped there. The summary lists them.

What it changes on the system
  Nothing. The two libraries are loaded only by the commands run.sh starts
  (through the OCL_ICD_VENDORS environment variable). All output goes to a
  results-<host>-<date> directory and .tar.gz inside this directory.

What to send back
  The results-<host>-<date>.tar.gz file, unedited.
