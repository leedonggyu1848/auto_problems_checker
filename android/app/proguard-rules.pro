# Preserve ONNX Runtime Java classes and members looked up via JNI in R8-minified release builds.
# https://onnxruntime.ai/docs/build/android.html#note-proguard-rules-for-r8-minimization-android-app-builds-to-work
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**

# Preserve default constructors of ML Kit / Firebase ComponentRegistrar implementations
# instantiated via reflection by ComponentDiscovery in R8 full mode (AGP 9+).
-keep class * implements com.google.firebase.components.ComponentRegistrar {
    public <init>();
}
