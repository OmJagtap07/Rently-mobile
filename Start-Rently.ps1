$ErrorActionPreference = "Stop"

# Rently local development launcher
$ProjectRoot = "D:\My Android Project\Rently"
$AppDir = Join-Path $ProjectRoot "app"
$SdkDir = "D:\Android\SDK"
$Adb = Join-Path $SdkDir "platform-tools\adb.exe"
$EmulatorExe = Join-Path $SdkDir "emulator\emulator.exe"
$AvdName = "Medium_Phone_API_37.0"
$FirebaseProjectId = "tripcircule"
$FirebasePorts = @(9099, 8080, 5001, 4000)

function Test-ListeningPort([int]$Port) {
    return [bool](Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue |
        Select-Object -First 1)
}

function Get-AndroidEmulatorDevice {
    $lines = & $Adb devices
    foreach ($line in $lines) {
        if ($line -match '^(emulator-\d+)\s+device(\s|$)') {
            return $Matches[1]
        }
    }
    return $null
}

function Get-AndroidPhysicalDevices {
    $lines = & $Adb devices
    foreach ($line in $lines) {
        if ($line -match '^(\S+)\s+(device|unauthorized|offline)(\s|$)') {
            $deviceId = $Matches[1]
            $deviceStatus = $Matches[2]
            if ($deviceId -notmatch '^emulator-\d+$') {
                [PSCustomObject]@{
                    Id = $deviceId
                    Status = $deviceStatus
                }
            }
        }
    }
}

Write-Host ""
Write-Host "======================================" -ForegroundColor Cyan
Write-Host "       Rently Local Development       " -ForegroundColor Cyan
Write-Host "======================================" -ForegroundColor Cyan
Write-Host ""

if (-not (Test-Path (Join-Path $ProjectRoot "firebase.json"))) {
    throw "firebase.json not found at $ProjectRoot"
}
if (-not (Test-Path (Join-Path $AppDir "pubspec.yaml"))) {
    throw "Flutter app pubspec.yaml not found at $AppDir"
}
if (-not (Test-Path $Adb)) {
    throw "ADB not found: $Adb"
}
if (-not (Test-Path $EmulatorExe)) {
    throw "Android Emulator not found: $EmulatorExe"
}
if (-not (Get-Command npx -ErrorAction SilentlyContinue)) {
    throw "npx is not on PATH. Install Node.js and ensure npx is available."
}
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    throw "Flutter is not on PATH. Open a terminal where 'flutter --version' works."
}

# Start Firebase Emulator Suite only when none of its expected ports are in use.
$openPorts = @($FirebasePorts | Where-Object { Test-ListeningPort $_ })

if ($openPorts.Count -eq 0) {
    Write-Host "[1/3] Starting Firebase Auth, Firestore and Functions emulators..." -ForegroundColor Yellow
    $firebaseCommand = "Set-Location -LiteralPath '$ProjectRoot'; npx -y firebase-tools@latest emulators:start --project '$FirebaseProjectId' --only auth,firestore,functions"
    $encodedCommand = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($firebaseCommand))
    Start-Process -FilePath "powershell.exe" -ArgumentList "-NoExit -NoProfile -ExecutionPolicy Bypass -EncodedCommand $encodedCommand" | Out-Null
}
elseif ($openPorts.Count -eq $FirebasePorts.Count) {
    Write-Host "[1/3] Firebase Emulator Suite already appears to be running." -ForegroundColor Green
}
else {
    $missing = @($FirebasePorts | Where-Object { -not (Test-ListeningPort $_) })
    throw "Some Firebase emulator ports are already occupied, but not all expected ports are listening. Open ports: $($openPorts -join ', '). Missing ports: $($missing -join ', '). Check the Firebase emulator terminal before continuing; this launcher will not start a second suite."
}

Write-Host "      Waiting for Firebase emulator ports..." -ForegroundColor Gray
$firebaseDeadline = (Get-Date).AddSeconds(150)
do {
    $readyPorts = @($FirebasePorts | Where-Object { Test-ListeningPort $_ })
    if ($readyPorts.Count -eq $FirebasePorts.Count) { break }
    Start-Sleep -Seconds 2
} while ((Get-Date) -lt $firebaseDeadline)

if ($readyPorts.Count -ne $FirebasePorts.Count) {
    throw "Firebase emulators did not open all expected ports within 150 seconds. Check the Firebase emulator terminal for errors."
}
Write-Host "      Firebase emulators are ready." -ForegroundColor Green

# Start ADB and select a physical phone or virtual device.
Write-Host "[2/3] Select Android device..." -ForegroundColor Yellow
& $Adb start-server | Out-Null
$targetChoice = Read-Host "Run on a (P)hysical phone or (V)irtual device? [P/V]"
if ([string]::IsNullOrWhiteSpace($targetChoice)) {
    $targetChoice = "V"
}

switch ($targetChoice.Trim().ToUpperInvariant()) {
    "P" {
        $physicalDevices = @(Get-AndroidPhysicalDevices)
        $readyDevices = @($physicalDevices | Where-Object { $_.Status -eq "device" })
        if ($readyDevices.Count -eq 0) {
            if ($physicalDevices.Count -gt 0) {
                $statuses = @($physicalDevices | ForEach-Object { "$($_.Id): $($_.Status)" })
                throw "No authorized physical phone is ready. Device status: $($statuses -join ', '). Unlock the phone and approve USB debugging."
            }
            throw "No physical Android phone found. Connect it, enable USB debugging, and run 'adb devices -l' to verify."
        }

        if ($readyDevices.Count -eq 1) {
            $deviceId = $readyDevices[0].Id
        }
        else {
            Write-Host "      Authorized physical devices:" -ForegroundColor Gray
            foreach ($device in $readyDevices) {
                Write-Host "        $($device.Id)" -ForegroundColor Gray
            }
            $deviceId = Read-Host "Enter the phone serial to use"
            if (-not ($readyDevices | Where-Object { $_.Id -eq $deviceId })) {
                throw "The selected serial is not an authorized physical phone."
            }
        }
        $runTarget = "physical"
    }
    "V" {
        Write-Host "      Checking Android Emulator..." -ForegroundColor Gray
        $deviceId = Get-AndroidEmulatorDevice

        if (-not $deviceId) {
            $adbLines = & $Adb devices
            $offlineLine = $adbLines | Where-Object { $_ -match '^emulator-\d+\s+offline(\s|$)' } | Select-Object -First 1

            if ($offlineLine) {
                throw "An Android emulator is registered as OFFLINE. Close its window normally, then run this launcher again. Do not wipe its data."
            }

            Write-Host "      Launching $AvdName without restoring the saved snapshot..." -ForegroundColor Yellow
            Start-Process -FilePath $EmulatorExe -ArgumentList @("-avd", $AvdName, "-no-snapshot-load") | Out-Null

            $deviceDeadline = (Get-Date).AddSeconds(240)
            do {
                Start-Sleep -Seconds 3
                $deviceId = Get-AndroidEmulatorDevice
            } while (-not $deviceId -and (Get-Date) -lt $deviceDeadline)

            if (-not $deviceId) {
                throw "Android Emulator did not register with ADB within 240 seconds. Check the emulator window."
            }
        }
        $runTarget = "virtual"
    }
    default {
        throw "Choose P for physical phone or V for virtual device."
    }
}
Write-Host "      Detected $deviceId. Waiting for Android to finish booting..." -ForegroundColor Gray

$bootDeadline = (Get-Date).AddSeconds(240)
$bootCompleted = ""
do {
    try {
        $bootCompleted = (& $Adb -s $deviceId shell getprop sys.boot_completed 2>$null | Out-String).Trim()
    } catch {
        $bootCompleted = ""
    }
    if ($bootCompleted -eq "1") { break }
    Start-Sleep -Seconds 3
} while ((Get-Date) -lt $bootDeadline)

if ($bootCompleted -ne "1") {
    throw "Android did not report sys.boot_completed=1 within 240 seconds. Check the emulator window."
}
Write-Host "      Android is ready." -ForegroundColor Green

# Physical phones need ADB reverse; Android virtual devices use 10.0.2.2.
if ($runTarget -eq "physical") {
    Write-Host "      Setting up Firebase emulator port forwarding..." -ForegroundColor Gray
    foreach ($port in @(9099, 8080, 5001)) {
        & $Adb -s $deviceId reverse "tcp:$port" "tcp:$port"
        if ($LASTEXITCODE -ne 0) {
            throw "Could not forward emulator port $port to $deviceId."
        }
    }

    $reverseMappings = (& $Adb -s $deviceId reverse --list | Out-String)
    foreach ($port in @(9099, 8080, 5001)) {
        if ($reverseMappings -notmatch "tcp:$port\s+tcp:$port") {
            throw "ADB reverse mapping for port $port is missing on $deviceId."
        }
    }
    $firebaseHost = "localhost"
}
else {
    $firebaseHost = "10.0.2.2"
}

# Launch Flutter with the local Firebase emulators explicitly enabled.
Write-Host "[3/3] Starting Rently with local Firebase emulators..." -ForegroundColor Yellow
Set-Location -LiteralPath $AppDir

flutter run -d $deviceId `
    --dart-define=USE_FIREBASE_EMULATORS=true `
    --dart-define=FIREBASE_EMULATOR_HOST=$firebaseHost

if ($LASTEXITCODE -ne 0) {
    throw "flutter run exited with code $LASTEXITCODE."
}

Write-Host ""
Write-Host "Flutter run has ended. Firebase emulators and Android Emulator may still be running." -ForegroundColor Cyan
