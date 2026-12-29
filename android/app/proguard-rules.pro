# Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
# Licensed under the PolyForm Noncommercial License 1.0.0.
# Commercial use is prohibited without separate written authorization.
# See LICENSE and COMMERCIAL.md in the repository root.

# Patch #1 (M4 Step 8): Explicit R8 anti-strip guards for Android components,
# native MethodChannel / EventChannel handlers, and offline reminder pipeline.
-keepattributes *Annotation*
-keep class io.github.yui0818.periodiq.MainActivity { *; }
-keep class io.github.yui0818.periodiq.MainActivity$PiqJsBridge { *; }
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}
-keep class io.github.yui0818.periodiq.ReminderReceiver { *; }
-keep class io.github.yui0818.periodiq.ExportShareProvider { *; }
-keep class io.github.yui0818.periodiq.*Handler { *; }
-keep class io.github.yui0818.periodiq.PpgCameraHandler { *; }
-keep class io.github.yui0818.periodiq.PpgCameraHandler$* { *; }
-keepclasseswithmembers class io.github.yui0818.periodiq.Pbkdf2Handler {
    native <methods>;
}
-keep class io.github.yui0818.periodiq.ReminderScheduler { *; }
-keep class io.github.yui0818.periodiq.ReminderSlotCryptoStore { *; }
-keep class io.github.yui0818.periodiq.ReminderStrings { *; }
-keep class io.github.yui0818.periodiq.StoredReminderSlot { *; }
-keep class io.github.yui0818.periodiq.EncryptedReminderPayload { *; }

# Keep Flutter engine embedding and JNI bridges intact under full R8 mode.
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }

# Keep compile-time notification icon drawable reference.
-keepclassmembers class io.github.yui0818.periodiq.R$drawable {
    public static int ic_stat_periodiq_reminder;
}

# Flutter embedding references optional Google Play deferred-component classes
# that are intentionally absent from this 100% offline build.
-dontwarn com.google.android.play.core.**
