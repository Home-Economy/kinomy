# R8 / ProGuard rules for Kinomy release builds

# Preserve kotlinx.serialization models and generated serializers
-keepattributes *Annotation*, InnerClasses
-dontnote kotlinx.serialization.AnnotationsKt

-keepclassmembers class kotlinx.serialization.json.** {
    *** Companion;
}
-keepclasseswithmembers class kotlinx.serialization.json.** {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep,includedescriptorclasses class com.jiayangchen.kinomy.**$$serializer { *; }
-keepclassmembers class com.jiayangchen.kinomy.** {
    *** Companion;
}
-keepclasseswithmembers class com.jiayangchen.kinomy.** {
    kotlinx.serialization.KSerializer serializer(...);
}

# Keep Android entry points referenced from AndroidManifest.xml
-keep class com.jiayangchen.kinomy.KinomyApplication { *; }
-keep class com.jiayangchen.kinomy.MainActivity { *; }
-keep class com.jiayangchen.kinomy.KinomyMessagingService { *; }
