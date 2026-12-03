# Handoff for an AI coding assistant: run muladd_probe 4 on this Mac

You are helping the owner of this Mac run a short GPU measurement for the distributed.net RC5-72 OpenCL
client. Your job is to build one C program, run it (a second time if the owner wants), check that the runs
completed, and leave the complete output files for the owner to send back. Do not interpret or summarise the numbers for the
developers; they need the raw files.

## What the program does

`muladd_probe.c` builds the RC5-72 OpenCL kernels in `kernels/` with Apple's OpenCL, checks each of 36
variants against known answers, and then times them for about two minutes. It runs on fixed test keys
only. It uses no network, writes no files (output goes to the terminal), and does no project work.

## Rules

- Do not edit `muladd_probe.c`, anything in `kernels/`, or the build command. The results are only
  comparable if every tester runs the same code. If something fails, report it; do not fix it.
- Do not install anything except Apple's Command Line Tools, and ask the owner before you start that
  install (`xcode-select --install` opens a dialog the owner has to accept).
- Do not upload, post or send the results anywhere. Leave the files for the owner.
- Do not run other GPU-heavy programs at the same time, and ask the owner to keep the Mac idle and, on a
  laptop, plugged in, until the runs are done.
- Keep the output files complete and unedited. Do not trim, reformat or re-run a single variant.

## Steps

1. Check the platform. It must be macOS on Apple Silicon:

       uname -sm            # expect: Darwin arm64
       sw_vers
       sysctl -n hw.model
       system_profiler SPDisplaysDataType | grep -E "Chipset Model|Total Number of Cores"

   Save this output; it goes into `system.txt` in step 6.

2. Check the files arrived intact. From this folder:

       shasum -a 256 -c SHA256SUMS

   Every line must say `OK`. If any line fails, stop and tell the owner.

3. Check that a C compiler exists:

       cc --version

   If it is missing, ask the owner to run `xcode-select --install`, then continue.

4. Build, exactly like this, from this folder:

       cc -O2 -o muladd_probe muladd_probe.c -framework OpenCL 2>&1 | tee build.txt

   An empty `build.txt` is normal. Warnings are not fatal; keep them in `build.txt`. If the build fails,
   stop and give the owner `build.txt`.

5. Run it from this folder (a run takes about two minutes; it prints a progress line every 30 rounds):

       ./muladd_probe | tee result1.txt

   Then ask the owner whether to make a second run (another two minutes; it shows whether the numbers
   repeat). If they agree, run it right after the first:

       ./muladd_probe | tee result2.txt

   Use a long enough timeout for your shell tool (at least 5 minutes per run), or run it in the
   background and wait for it to exit. Do not interrupt a run that is printing progress lines.

6. Write `system.txt` with the output of step 1, plus the Mac model and GPU core count as the owner
   would name it (for example "Mac Studio M5 Ultra, 80-core GPU").

## Check that a run is complete

For `result1.txt`, and `result2.txt` if there is one:

- The first line starts with `muladd_probe 4`.
- The `device:` line names the Apple GPU, and `build options:` shows `-D APPLE_M=<n>`.
- The `correctness:` section has 36 lines that say `passed`:

      grep -c "passed:" result1.txt        # expect 36

- The file ends with the results table (36 rows, one per variant) and the paragraph that starts
  `"vs current" is the median`.
- Under each variant in `building and sizing:` there is a `kernel:` line and one or more `binary:` lines
  (driver details and a fingerprint of the compiled kernel). They are expected; do not interpret them.
- The line `one launch by the event timestamps / by the host clock` may show a small number such as
  0.023 followed by a note that the host clock is used. That is expected on Apple GPUs; it is not an error.

If a variant says `FAILED`, `BUILD FAILED` or `failed`, or the run stops early, keep the file as it is
and tell the owner. Do not re-run with changes.

## What to give the owner

These files, complete and unedited:

- `result1.txt`
- `result2.txt`, if you made a second run
- `build.txt`
- `system.txt`

For example, put them in one archive (leave out `result2.txt` if there is none):

    zip probe4-results.zip result1.txt result2.txt build.txt system.txt

Then tell the owner the archive is ready to send back, and mention anything unusual you saw (a failed
check, a build warning, a run that was interrupted). Do not add your own analysis of the numbers.
