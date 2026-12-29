# FeroCalc R8 / ProGuard Hardened Keep Rules
# Preserves Flutter engine/plugin channels, AdMob/UMP/Mediation SDKs,
# AndroidX runtime components, and reflection-based JSON/model classes.

# ==============================================================================
# General Attributes & Annotations
# ==============================================================================
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod,SourceFile,LineNumberTable
-keep @androidx.annotation.Keep class * { *; }
-keepclassmembers class * {
    @androidx.annotation.Keep *;
}

# ==============================================================================
# Flutter Core & App Entrypoint
# ==============================================================================
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.embedding.** { *; }
-dontwarn io.flutter.embedding.**
-keep class com.ferocalc.app.MainActivity { *; }

# ==============================================================================
# Google Mobile Ads SDK & Google Ads Mediation
# ==============================================================================
-keep class com.google.android.gms.ads.** { *; }
-keep interface com.google.android.gms.ads.** { *; }
-keep class com.google.ads.** { *; }
-keep interface com.google.ads.** { *; }
-keep class io.flutter.plugins.googlemobileads.** { *; }
-dontwarn com.google.android.gms.ads.**
-dontwarn com.google.ads.**

# ==============================================================================
# Google User Messaging Platform (UMP)
# ==============================================================================
-keep class com.google.android.ump.** { *; }
-keep interface com.google.android.ump.** { *; }
-dontwarn com.google.android.ump.**

# ==============================================================================
# AdMob Mediation Partner SDKs & Adapters
# ==============================================================================
# Meta Audience Network
-keep class com.facebook.ads.** { *; }
-keep interface com.facebook.ads.** { *; }
-dontwarn com.facebook.ads.**

# Unity Ads
-keep class com.unity3d.** { *; }
-keep interface com.unity3d.** { *; }
-dontwarn com.unity3d.**

# AppLovin (future / optional mediation adapter support)
-keep class com.applovin.** { *; }
-keep interface com.applovin.** { *; }
-dontwarn com.applovin.**

# ==============================================================================
# AndroidX WorkManager, Room, SQLite, Startup & WebKit
# ==============================================================================
-keep class androidx.work.** { *; }
-keepclassmembers class * extends androidx.work.Worker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}
-keepclassmembers class * extends androidx.work.ListenableWorker {
    public <init>(android.content.Context, androidx.work.WorkerParameters);
}

-keep class androidx.room.** { *; }
-keep class * extends androidx.room.RoomDatabase { *; }
-keep class androidx.sqlite.** { *; }
-keep class android.database.sqlite.** { *; }

-keep class androidx.startup.** { *; }
-keep class * extends androidx.startup.Initializer { *; }

-keep class androidx.webkit.** { *; }
-keep class android.webkit.** { *; }
-keep class io.flutter.plugins.webviewflutter.** { *; }
-keepclassmembers class * {
    @android.webkit.JavascriptInterface <methods>;
}

# ==============================================================================
# Pubspec Plugins (PDF/Print, Share Plus, URL Launcher, Path Provider, Prefs)
# ==============================================================================
-keep class android.print.** { *; }
-keep class androidx.print.** { *; }
-keep class dev.fluttercommunity.plus.share.** { *; }
-keep class io.flutter.plugins.urllauncher.** { *; }
-keep class androidx.browser.** { *; }
-keep class io.flutter.plugins.pathprovider.** { *; }
-keep class io.flutter.plugins.sharedpreferences.** { *; }
-keep class androidx.datastore.** { *; }
-keep class androidx.preference.** { *; }

# ==============================================================================
# Reflection-Based Model / JSON / Serialization Classes
# ==============================================================================
-keep class com.ferocalc.app.** { *; }
-keep class com.google.gson.** { *; }
-keep class com.google.protobuf.** { *; }
-keepclassmembers class * {
    @com.google.gson.annotations.SerializedName <fields>;
}
-keepclassmembers class * {
    @org.json.JSONObject *;
}
