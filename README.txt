clbindump - save the compiled OpenCL kernels from a GPU driver

What it does
  Builds the rc5-72 OpenCL kernels (and seven one-line probe kernels) on every OpenCL GPU in the machine, with
  the same build option the dnetc client uses (-cl-std=CL1.1), and saves the compiled program binary the driver
  returns for each file. Nothing is executed on the GPU. No network access, no installation; it writes only into
  a "results" folder next to it. OpenCL is loaded at run time, so the program needs nothing beyond the driver.

Windows on Snapdragon (ARM64)
  1. Unzip clbindump-win-arm64.zip into a folder.
  2. In that folder run:   clbindump.exe
  3. Pack the results:     tar -a -c -f results.zip results
  4. Copy results.zip off the machine.

Linux ARM64 (e.g. Qualcomm Linux on a Dragonwing board)
  1. Unpack:               tar xzf clbindump-linux-arm64.tar.gz && cd clbindump-linux-arm64
  2. Run:                  ./clbindump
  3. Pack the results:     tar czf results.tar.gz results
  4. Copy results.tar.gz off the machine.

What the output holds
  results/devN/info.txt    platform, device name, driver version, extensions, build logs, binary sizes, and per
                           kernel the work-group size, preferred multiple and private/local memory the driver reports
  results/devN/*.bin       the compiled program binaries
  No user name, host name or serial number is recorded.

The console shows one line per kernel file ("built, binary N bytes"). It takes a few seconds.
