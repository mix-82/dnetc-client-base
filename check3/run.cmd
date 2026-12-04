@echo off
rem check3 on a Qualcomm Device Cloud Windows machine: runs the probe 3 kernels on the GPU and compares every
rem result with a CPU reference, with three sets of build options. Takes a few seconds; nothing is fetched or sent.
rem Two files go to C:\Temp\QDC_Logs\check3, which the device cloud collects when the session ends.
cd /d "%~dp0"
set OUT=C:\Temp\QDC_Logs\check3
if not exist %OUT% mkdir %OUT%
ver > system.txt 2>&1
powershell -NoProfile -Command "Get-CimInstance Win32_OperatingSystem | Format-List Caption,Version,BuildNumber,OSArchitecture" >> system.txt 2>&1
powershell -NoProfile -Command "Get-CimInstance Win32_VideoController | Format-List Name,DriverVersion,DriverDate,VideoProcessor" >> system.txt 2>&1
reg query HKLM\SOFTWARE\Khronos\OpenCL\Vendors >> system.txt 2>&1
rem The GPU driver's files (names, sizes, versions): which compiler libraries the driver ships
echo --- OpenCL driver registered for the display adapter >> system.txt
reg query "HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}" /v OpenCLDriverName /s >> system.txt 2>&1
echo --- files in the display driver folders >> system.txt
powershell -NoProfile -Command "Get-CimInstance Win32_VideoController | ForEach-Object { $_.InstalledDisplayDrivers -split ',' } | Where-Object { $_ -like '*\*' } | ForEach-Object { Split-Path $_ } | Sort-Object -Unique | ForEach-Object { 'folder: ' + $_; Get-ChildItem $_ -Recurse -File | Select-Object Name, Length, @{n='Version';e={$_.VersionInfo.FileVersion}}, @{n='Description';e={$_.VersionInfo.FileDescription}} | Format-Table -AutoSize | Out-String -Width 300 }" >> system.txt 2>&1
echo --- llvm and OpenCL files anywhere in the driver store >> system.txt
powershell -NoProfile -Command "Get-ChildItem C:\Windows\System32\DriverStore\FileRepository -Recurse -File -Include *llvm*,*opencl* -ErrorAction SilentlyContinue | Select-Object FullName, Length, @{n='Version';e={$_.VersionInfo.FileVersion}} | Format-Table -AutoSize | Out-String -Width 300" >> system.txt 2>&1
check3.exe probe.cl > check3.txt 2>&1
echo check3 exit code %ERRORLEVEL% >> check3.txt
type check3.txt
copy /y system.txt %OUT%\00-system.txt >nul
copy /y check3.txt %OUT%\10-check3.txt >nul
echo.
echo Results copied to %OUT%. They are uploaded when the session ends.
