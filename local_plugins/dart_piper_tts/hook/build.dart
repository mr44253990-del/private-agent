import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (input.config.code.targetArchitecture == Architecture.x64 &&
        input.config.code.targetOS == OS.macOS) {
      stdout.write('Skipping intel mac, ort does not support it');
      return;
    }

    // Rakib Assistant patch (2026-11-30): ort 2.0.0-rc.12 ships no
    // prebuilt ONNX Runtime binaries for Android on any ABI except
    // aarch64 — the x86_64 (and armv7) Rust build fails with
    // "ort does not provide prebuilt binaries for the target
    // `x86_64-linux-android`". Skip the native build there; the app
    // gates Piper to arm64 in Dart (PiperTtsEngine.piperNativeSupported)
    // and falls back to System TTS, so the missing library is never
    // loaded on those ABIs. Upstream only skipped Intel macOS.
    if (input.config.code.targetOS == OS.android &&
        input.config.code.targetArchitecture != Architecture.arm64) {
      stdout.write(
        'Skipping Android ${input.config.code.targetArchitecture}, '
        'ort has no prebuilt binaries for it; Piper TTS is arm64-only',
      );
      return;
    }

    await const RustBuilder(
      assetName: 'src/ffi.g.dart',
    ).run(input: input, output: output);
  });
}
