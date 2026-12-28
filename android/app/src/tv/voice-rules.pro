# JNA binds Vosk by the names of its native methods and pointer classes.
-keep class com.sun.jna.* { *; }
-keepclassmembers class * extends com.sun.jna.* { public *; }
-keep class org.vosk.LibVosk { *; }
-dontwarn java.awt.**
