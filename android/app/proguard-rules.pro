# R8 / ProGuard keep rules for the Rakib Assistant release build.
#
# Release builds enable minifyEnabled + shrinkResources (see
# android/app/build.gradle.kts). These rules keep everything that is
# reached by reflection, from the AndroidManifest, over JNI / FFI, or
# through Flutter's plugin registrant from being stripped or renamed.
# Most plugins ship their own consumer ProGuard rules; the rules below
# cover the app's own code and the known reflection/JNI boundaries.

# Keep attributes R8 needs for serialization / reflection.
-keepattributes *Annotation*, Signature, Exceptions, InnerClasses, EnclosingMethod
-keepattributes SourceFile, LineNumberTable

# --- App's own code: MainActivity, Accessibility service, Telegram
# foreground service, background receiver, and everything else in the
# app package. These are referenced from AndroidManifest.xml and from
# Flutter method channels by class name.
-keep class com.orailnoor.privateagent.** { *; }
-keepclassmembers class com.orailnoor.privateagent.** { *; }

# --- Flutter embedding + generated plugin registrant (reached by
# reflection from the Flutter engine / GeneratedPluginRegistrant).
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.orailnoor.privateagent.GeneratedPluginRegistrant { *; }

# --- Flutter deferred components reference Play Core, which is not a
# dependency (the app uses no deferred components). R8 in AGP 9 treats
# the missing classes as an error without this.
-dontwarn com.google.android.play.core.**

# --- JNI / FFI: any native method, and the classes that declare them.
# Covers flutter_secure_storage, record, path_provider, dart:ffi
# lookups and the Piper/ONNX native bridge (libdart_piper_tts_native.so
# is loaded via Dart FFI, so its Dart-side bindings must survive).
-keepclasseswithmembernames class * {
    native <methods>;
}
-keep class ai.onnxruntime.** { *; }
-keep class com.sun.jna.** { *; }
-dontwarn ai.onnxruntime.**
-dontwarn com.sun.jna.**

# --- Android framework types reached by reflection / Parcelable.
-keep class * extends android.os.Parcelable { *; }
-keep class * implements android.os.Parcelable { *; }
-keepclassmembers class * implements android.os.Parcelable {
    public static final android.os.Parcelable$Creator *;
}
-keep class * implements java.io.Serializable { *; }
-keepclassmembers enum * {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}

# --- Services / receivers / providers declared in the manifest.
-keep public class * extends android.app.Service
-keep public class * extends android.content.BroadcastReceiver
-keep public class * extends android.content.ContentProvider
-keep public class * extends android.accessibilityservice.AccessibilityService

# --- Plugins that use reflection / annotations.
# EncryptedSharedPreferences (flutter_secure_storage).
-keep class androidx.security.crypto.** { *; }
-dontwarn androidx.security.crypto.**
# Shizuku (optional, provider declared in the manifest).
-keep class rikka.shizuku.** { *; }
-dontwarn rikka.shizuku.**
# WorkManager / datastore / protobuf used by plugins.
-keep class androidx.work.** { *; }
-dontwarn androidx.work.**
-dontwarn com.google.protobuf.**
-dontwarn com.google.common.**

# --- Overlay window plugin (vendored local plugin; its service and
# view are started by class name from the Dart side).
-keep class **.flutter_overlay_window.** { *; }

# Keep Flutter's method-channel handler names used by MainActivity.
-keepclassmembers class * {
    void onMethodCall(io.flutter.plugin.common.MethodCall, io.flutter.plugin.common.MethodChannel$Result);
}
