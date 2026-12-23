REN TLY LOCAL DEVELOPMENT LAUNCHER
=================================

Install
-------
1. Extract Start-Rently.ps1 and Start-Rently.cmd into:
   D:\My Android Project\Rently

2. Double-click Start-Rently.cmd.

What it does
------------
- Starts Firebase Auth, Firestore and Functions emulators if they are not already running.
- Uses Firebase project ID "tripcircule" for the local emulator suite.
- Starts AVD "Medium_Phone_API_37.0" with -no-snapshot-load if no Android emulator is connected.
- Waits for ADB and Android boot completion.
- Runs the Flutter app with:
    USE_FIREBASE_EMULATORS=true
    FIREBASE_EMULATOR_HOST=10.0.2.2

Keep the Firebase emulator PowerShell window open while testing.
When Flutter starts, use the Flutter terminal's "q" command to stop the debug session.

Important
---------
- This launcher does not wipe or delete your AVD data.
- It does not deploy Firebase rules or functions to production.
- It currently starts Auth, Firestore and Functions only, matching the current firebase.json.
- The current firebase.json does NOT configure a Firebase Storage emulator. If Rently uploads images to Firebase Storage, do not assume those uploads are local; configure and verify the Storage emulator before testing uploads with production data.
- If an emulator is already registered as OFFLINE, the launcher stops and asks you to close it normally. It will not wipe data or start a second emulator.
- If some Firebase ports are occupied but the full suite is not running, the launcher stops rather than starting a duplicate suite.

Manual stop
-----------
- Stop Flutter with "q" in its terminal.
- Close the Android Emulator normally.
- In the Firebase emulator terminal, press Ctrl+C to stop the local Firebase services.

Known machine paths used
------------------------
Project root: D:\My Android Project\Rently
Flutter app:  D:\My Android Project\Rently\app
Android SDK:  D:\Android\SDK
AVD:          Medium_Phone_API_37.0
