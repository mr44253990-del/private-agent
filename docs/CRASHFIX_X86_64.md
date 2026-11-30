# Launch crash on RunCloud x86_64 — root cause and fix

Date: 2026-11-30. Branch: `feature/rakib-assistant-v1-crashfix`
(off `feature/rakib-assistant-v1` @ `53cddae`).

## What happened

The Phase-1 debug APK (v1.1.0+2100, arm64-only, ~125 MB) installed on
the RunCloud Pixel Android 16 x86_64 emulator but crashed on every
launch (3/3): system dialog "Rakib Assistant keeps stopping", no app
UI ever, accessibility tree 12 nodes, all system dialog, no app nodes.
Screenshots: `~/workspace/exports/rakib-assistant-runcloud/03-crash-repro.png`,
`04-relaunch.png`.

## Crash stack (captured live with `runcloud android logs --follow`
during a relaunch, session `b403cf54-9826-4581-863d-86d7a3820442`)

```
11-30 03:32:08.824  9802  9818 D nativeloader: Load libflutter.so ...
  dlopen failed: library "libflutter.so" not found
11-30 03:32:08.825  9802  9818 D nativeloader: Load /data/user/0/com.orailnoor.privateagent/app_lib/libflutter.so ...
  dlopen failed: "/data/data/com.orailnoor.privateagent/app_lib/libflutter.so"
  is for EM_AARCH64 (183) instead of EM_X86_64 (62)
11-30 03:32:08.826  9802  9802 E FlutterLoader: Flutter initialization failed.
  java.util.concurrent.ExecutionException: java.lang.UnsatisfiedLinkError:
  dlopen failed: ".../libflutter.so" is for EM_AARCH64 (183) instead of EM_X86_64 (62)
11-30 03:32:08.829  9802  9802 E AndroidRuntime: FATAL EXCEPTION: main
  java.lang.RuntimeException: Unable to start activity
  ComponentInfo{com.orailnoor.privateagent/com.orailnoor.privateagent.MainActivity}:
  java.lang.RuntimeException: java.util.concurrent.ExecutionException:
  java.lang.UnsatisfiedLinkError: dlopen failed: ".../libflutter.so"
  is for EM_AARCH64 (183) instead of EM_X86_64 (62)
```

## Root cause

ABI mismatch, not an app bug. The APK was built with
`flutter build apk --debug --target-platform android-arm64`, so it
contained `lib/arm64-v8a/libflutter.so` and
`lib/arm64-v8a/libdart_piper_tts_native.so` but no `lib/x86_64/libflutter.so`
(the x86_64 folder held only two tiny plugin libs). On the x86_64
emulator the Flutter engine could not load at all, so `MainActivity`
died in `FlutterLoader.ensureInitializationComplete` before any Dart
code ran. Nothing in the app's own code was reached — no secure
storage, overlay, Telegram or accessibility init was involved.

This crash does NOT affect the user's arm64 Infinix phone: there the
arm64 libflutter.so loads normally. It only blocks x86_64 devices —
which is exactly what RunCloud's emulator is.

## Fix

1. CI debug build now targets both ABIs:
   `flutter build apk --debug --target-platform android-arm64,android-x64`
   (`.github/workflows/android-apk.yml`). armeabi-v7a stays excluded:
   ONNX Runtime ships no armv7 prebuilts.
2. Piper TTS is arm64-only by native library, so it is now gated in
   code (`lib/services/voice_engine.dart`,
   `PiperTtsEngine.piperNativeSupported` using `dart:ffi` `Abi.current()`):
   on any non-arm64 ABI it reports unavailable before touching FFI or
   the filesystem, and `VoiceEngine._ensureTts` falls back to System
   TTS with a visible message. No native-library load is ever attempted
   on x86_64.
3. Tests: `test/phase1_test.dart` group "Piper ABI gate" asserts the
   gate is false on the (x86_64) test host and `isAvailable` is false.

### Second blocker found by CI: ort has no x86_64 Android binaries

The first fix above made CI fail in the `dart_piper_tts` Rust hook:

```
error: ort-sys@2.0.0-rc.12: ort does not provide prebuilt binaries for
the target `x86_64-linux-android` with feature set (no features).
```

`dart_piper_tts` builds its Rust native library for every target ABI,
and ONNX Runtime only ships prebuilt binaries for `aarch64-linux-android`
(armv7 fails the same way). A single build targeting arm64+x86_64 can
therefore never complete while the stock package is used.

Fix: `dart_piper_tts` 0.2.6 is vendored under
`local_plugins/dart_piper_tts/` (same pattern as the already-vendored
`flutter_overlay_window`) with a `dependency_overrides` path entry in
`pubspec.yaml`. Its `hook/build.dart` already skipped Intel macOS for
the same reason; the vendored hook additionally returns early (no code
asset) for Android targets that are not arm64. The app's Dart-side ABI
gate means the absent library is never loaded on those ABIs. The
vendored copy is unmodified except for `hook/build.dart`; the 16 MB
under `rust/src/assets/` is the phonemizer ONNX model the Rust build
embeds, and is required for the arm64 build.

## Re-test

Re-test on RunCloud with the fixed debug APK from CI (same
install/launch/screenshot/accessibility/logs flow). Expected: home
appears, Piper shows as unavailable with the arm64-only reason, System
TTS is used. The fixed APK is larger (two copies of libflutter.so) —
that is the price of supporting both ABIs in one debug build.
