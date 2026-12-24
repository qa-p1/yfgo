# The engines call these by name from native code.
-keep class com.k2fsa.sherpa.onnx.** { *; }
-keep class org.maplibre.** { *; }
-keep class io.github.qap1.yfgo.** { *; }
# Scripts of the text reader that yfgo does not take along.
-dontwarn com.google.mlkit.vision.text.**
-dontwarn com.google.android.play.core.**
