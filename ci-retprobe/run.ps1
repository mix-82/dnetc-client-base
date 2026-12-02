# run.ps1: start every retprobe-*.exe under this folder 5 times, record exit code and time to exit (90 s limit),
# then the Application-log crash records for retprobe. Read-only apart from the output folder; changes no settings.
param([string]$Out)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$res = Join-Path $Out "results.txt"
$start = Get-Date
"$((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version) build $((Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion').UBR)" | Out-File -Encoding ascii $res
"cpu: $((Get-CimInstance Win32_Processor | Select-Object -First 1).Name)" | Out-File -Encoding ascii -Append $res
"started $($start.ToUniversalTime().ToString('yyyy-MM-dd HH:mm:ss')) UTC" | Out-File -Encoding ascii -Append $res
foreach ($exe in Get-ChildItem -Recurse -Filter "retprobe-*.exe" $here | Sort-Object FullName) {
  $rel = $exe.FullName.Substring($here.Length + 1)
  for ($i = 1; $i -le 5; $i++) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe.FullName
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.CreateNoWindow = $true
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = [Diagnostics.Process]::Start($psi)
    # read asynchronously: a process that never ends keeps its stdout open, and a plain read would wait forever
    $task = $p.StandardOutput.ReadToEndAsync()
    $done = $p.WaitForExit(90000)
    $sw.Stop()
    if ($done) {
      $code = "0x{0:X8}" -f $p.ExitCode
    } else {
      $code = "still running after 90 s (killed)"
      $p.Kill()
    }
    $null = $task.Wait(5000)
    $text = ""
    if ($task.IsCompleted) {
      $text = $task.Result.Trim()
    }
    "{0,-34} run {1}  exit {2}  {3,7} ms  output '{4}'" -f $rel, $i, $code, $sw.ElapsedMilliseconds, $text | Out-File -Encoding ascii -Append $res
  }
}
Start-Sleep -Seconds 5
$ev = Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = $start } -ErrorAction SilentlyContinue |
      Where-Object { ($_.Id -eq 1000 -or $_.Id -eq 1001) -and ($_.Message -match 'retprobe') }
$cr = Join-Path $Out "crash-records.txt"
"crash records since $start : $(@($ev).Count)" | Out-File -Encoding ascii $cr
foreach ($e in $ev) {
  "==== $($e.TimeCreated) id $($e.Id) provider $($e.ProviderName)" | Out-File -Encoding ascii -Append $cr
  $e.Message | Out-File -Encoding ascii -Append $cr
}
"crash records: $(@($ev).Count) (see crash-records.txt)" | Out-File -Encoding ascii -Append $res
Get-Content $res
