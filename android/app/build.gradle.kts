import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Push notifications need the Firebase project's google-services.json here (Firebase Console ›
// Project settings › Android app com.marinersgroup.bridge_one). Without it the app builds and
// runs as before, only without push.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "com.marinersgroup.bridge_one"
    // flutter_local_notifications needs 37 or later.
    compileSdk = maxOf(37, flutter.compileSdkVersion)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Needed by flutter_local_notifications (attendance reminders).
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.marinersgroup.bridge_one"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}

// An app bundle (AAB) goes to Google Play, where anyone can unpack it: it must never carry the
// database link or the mail account. Flutter hands the build's --dart-define values to Gradle,
// base64 each, in "dart-defines"; a bundle with one of these names is refused.
gradle.taskGraph.whenReady {
    val bundling = allTasks.any { it.project == project && it.name.startsWith("bundle") }
    if (!bundling) return@whenReady
    val names = (project.findProperty("dart-defines") as String?).orEmpty()
        .split(",")
        .filter { it.isNotBlank() }
        .map { String(Base64.getDecoder().decode(it)).substringBefore("=") }
    val secret = names.filter { it == "DATABASE_URL" || it.startsWith("SMTP_") }
    if (secret.isNotEmpty()) {
        throw GradleException("This app bundle would carry ${secret.joinToString()}. Build the AAB without --dart-define-from-file=.env.")
    }
}
