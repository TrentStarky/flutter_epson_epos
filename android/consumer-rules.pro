# The Epson ePOS2 SDK reaches its Java classes from native code (JNI) and by reflection.
-keep class com.epson.** { *; }
-dontwarn com.epson.**
