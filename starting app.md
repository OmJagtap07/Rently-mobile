# Starting Rently on Android

The physical-phone and Android-emulator commands below both connect to the
local Firebase Auth, Firestore, and Functions emulators.

## 1. Start Firebase emulators

Open a PowerShell terminal and leave it running:

```powershell
Set-Location "D:\My Android Project\Rently"
npx -y firebase-tools@latest emulators:start --only auth,firestore,functions --project tripcircule
```

Wait until Auth, Firestore, and Functions report that they are ready. The
Functions emulator also needs the local secrets in
`functions\.secret.local` for secret-backed features such as QR uploads.

> The current Firebase CLI requires JDK 25 or newer. If the emulator reports
> that the installed Java version is too old, install/select a JDK 25+ and
> restart the emulator command.

## 2. Run on a physical Android phone

Connect the phone over USB, enable USB debugging, and approve the computer on
the phone. In a second PowerShell terminal:

```powershell
Set-Location "D:\My Android Project\Rently\app"
adb devices -l
```

Use the serial shown for your phone in place of `CPH2667` below:

```powershell
adb -s CPH2667 reverse tcp:9099 tcp:9099
adb -s CPH2667 reverse tcp:8080 tcp:8080
adb -s CPH2667 reverse tcp:5001 tcp:5001
adb -s CPH2667 reverse --list
flutter devices
flutter run -d CPH2667 --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=FIREBASE_EMULATOR_HOST=localhost
```

The reverse list should include ports `9099`, `8080`, and `5001`. These
forwards let the phone's `localhost` reach the emulators on the computer. If
the phone is missing from `adb devices`, unlock it and accept the USB debugging
prompt; if it is listed as `unauthorized`, reconnect it and approve the prompt.

## 3. Run on an Android virtual device

Start an Android virtual device from Android Studio's **Device Manager**, or
from PowerShell if the configured SDK path and AVD name match your computer:

```powershell
& "D:\Android\SDK\emulator\emulator.exe" -avd "Medium_Phone_API_37.0"
```

Wait for Android to finish booting. In another PowerShell terminal:

```powershell
Set-Location "D:\My Android Project\Rently\app"
flutter devices
```

Use the emulator ID shown by `flutter devices` (commonly `emulator-5554`):

```powershell
flutter run -d emulator-5554 --dart-define=USE_FIREBASE_EMULATORS=true --dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2
```

The Android virtual device uses `10.0.2.2` to reach the computer hosting the
Firebase emulators. Do not use the physical-phone `adb reverse` commands for
the virtual device.

## Optional: use the launcher

Run `Start-Rently.cmd` from the repository folder. It starts the Firebase
emulators if needed, then prompts whether to use a physical phone or virtual
device. For a physical phone, the script sets up and verifies the ADB reverse
ports; for a virtual device, it launches the configured AVD.

Keep the Firebase emulator terminal open while the app is running. If Firestore
logs `ECONNREFUSED`, check that the emulators are still running and, for a
physical phone, verify or repeat the `adb reverse` commands for its serial.
