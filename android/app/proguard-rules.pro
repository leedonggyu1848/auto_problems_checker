# Preserve ONNX Runtime Java classes and members looked up via JNI in R8-minified release builds.
# https://onnxruntime.ai/docs/build/android.html#note-proguard-rules-for-r8-minimization-android-app-builds-to-work
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
