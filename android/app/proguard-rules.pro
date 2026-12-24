# Text recognition reads Latin script only (lib/inventory/purchase_scan.dart); the plugin also
# names the recognizers of other scripts, which are not in the app.
-dontwarn com.google.mlkit.vision.text.chinese.**
-dontwarn com.google.mlkit.vision.text.devanagari.**
-dontwarn com.google.mlkit.vision.text.japanese.**
-dontwarn com.google.mlkit.vision.text.korean.**

# WorkManager opens its Room database by looking up the generated WorkDatabase_Impl by name.
# With the ML Kit pose/segmentation libraries R8 dropped that constructor and the release build
# crashed on launch ("Failed to create an instance of androidx.work.impl.WorkDatabase").
-keep class * extends androidx.room.RoomDatabase { <init>(); }
-keep class androidx.work.impl.WorkDatabase_Impl { *; }
