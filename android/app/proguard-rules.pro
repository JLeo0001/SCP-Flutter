# Flutter-specific ProGuard rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }

# Keep generic signatures and annotations used by reflection-based plugins
-keepattributes *Annotation*
-keepattributes Signature

# Flutter 引擎对 Play 延迟组件（play core）的可选引用，未启用 deferred components 时可忽略
-dontwarn com.google.android.play.core.**
