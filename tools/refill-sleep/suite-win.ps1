# suite-win.ps1: mainline vs patched win64-amd64 OpenCL client on this PC's GPU.
# Runs -cpuinfo, -gpuinfo, -test, -stress, -bench, then 10 offline random packets
# per core (cores 0-3), first for mainline\ and then for patched\.
# Everything goes to one log file next to this script.
# Stop any other dnetc client first. Nothing is fetched from or sent to distributed.net.

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$log = Join-Path $here ("suite-win-" + (Get-Date -Format "yyyyMMdd-HHmmss") + ".log")

function Write-Log($text)
{
  Write-Host $text
  Add-Content -Path $log -Value $text -Encoding utf8
}

# dnetc.com can return before dnetc.exe has exited, so wait for it
function Wait-Client($dir)
{
  $exe = Join-Path $dir "dnetc.exe"
  while (Get-Process dnetc -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe })
  {
    Start-Sleep -Milliseconds 100
  }
}

function Run-Client($dir, $cmdline)
{
  Write-Log ""
  Write-Log ('$ dnetc.com ' + $cmdline)
  $out = Join-Path $dir "out.txt"
  $watch = [Diagnostics.Stopwatch]::StartNew()
  Push-Location $dir
  cmd /c "dnetc.com $cmdline > out.txt 2>&1"
  $rc = $LASTEXITCODE
  Wait-Client $dir
  Pop-Location
  $watch.Stop()
  $text = Get-Content -Path $out -Raw
  if ($text)
  {
    Write-Host $text
    Add-Content -Path $log -Value $text -Encoding utf8
  }
  Write-Log ("[exit code {0}, wall time {1:N1} s]" -f $rc, $watch.Elapsed.TotalSeconds)
}

if (Get-Process dnetc -ErrorAction SilentlyContinue)
{
  Write-Host "Another dnetc client is running. Stop it first, then run this again."
  exit 1
}

$os = Get-CimInstance Win32_OperatingSystem
$cpu = (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
$power = "unknown"
$battery = Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue
if ($battery)
{
  if ($battery.BatteryStatus -eq 2)
  {
    $power = "on AC power"
  }
  else
  {
    $power = "on battery"
  }
}
Write-Log ("# dnetc-client-base win64-amd64-opencl built on GitHub Actions; " + (Get-Content (Join-Path $here "commits.txt") -Raw).Trim().Replace("`r`n", ", ").Replace("`n", ", "))
Write-Log ("# " + $os.Caption + " " + $os.Version + ", " + $cpu + ", " + $power + ", " + (Get-Date).ToUniversalTime().ToString("yyyy-MM-dd HH:mm") + " UTC")
foreach ($gpu in Get-CimInstance Win32_VideoController)
{
  Write-Log ("# GPU: " + $gpu.Name + ", driver " + $gpu.DriverVersion)
}
Write-Log "# warm-up: one mainline -test first, so compiling the OpenCL kernels is not counted in either client's results"

Run-Client (Join-Path $here "mainline") "-test"

foreach ($name in "mainline", "patched")
{
  $dir = Join-Path $here $name
  Write-Log ""
  Write-Log "################ $name"
  foreach ($arg in "-cpuinfo", "-gpuinfo", "-test", "-stress", "-bench")
  {
    Run-Client $dir $arg
  }
  foreach ($core in 0, 1, 2, 3)
  {
    Run-Client $dir "-runoffline -nodisk -c $core -n 10"
  }
}

Write-Log ""
Write-Log "# done"
Write-Host ""
Write-Host "Log written to $log"
