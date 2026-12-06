pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.1.0" apply false
    id("org.jetbrains.kotlin.android") version "2.4.0" apply false
}

include(":app")

// AGP 9 rejects getDefaultProguardFile('proguard-android.txt') - it injects
// -dontoptimize - but flutter_inappwebview_android 1.1.3 still requests it in
// its own build.gradle. Gradle therefore dies while evaluating that plugin
// project ("A problem occurred evaluating project
// ':flutter_inappwebview_android'"), which breaks every flavor on a clean
// machine (GitHub's runner, the F-Droid pipe, a fresh checkout) even though
// the app never uses the old default. Rewrite the published file in the pub
// cache here, before any project is configured; the edit is idempotent and
// scoped to that one package directory.
val pubCacheRoots = listOfNotNull(
    System.getenv("PUB_CACHE")?.let { java.io.File(it) },
    System.getenv("LOCALAPPDATA")?.let { java.io.File(java.io.File(it, "Pub"), "Cache") },
    System.getProperty("user.home")?.let { java.io.File(it, ".pub-cache") },
)
val hostedPub = pubCacheRoots
    .map { java.io.File(it, "hosted/pub.dev") }
    .firstOrNull { it.isDirectory }
if (hostedPub != null) {
    hostedPub
        .listFiles { dir -> dir.isDirectory && dir.name.startsWith("flutter_inappwebview_android-") }
        ?.forEach { packageDir ->
            val buildGradle = java.io.File(packageDir, "android/build.gradle")
            if (!buildGradle.isFile) return@forEach
            try {
                val original = buildGradle.readText()
                val patched = original.replace(
                    "getDefaultProguardFile('proguard-android.txt')",
                    "getDefaultProguardFile('proguard-android-optimize.txt')",
                )
                if (patched != original) {
                    buildGradle.writeText(patched)
                    logger.lifecycle(
                        "settings.gradle.kts: patched AGP 9 proguard default in ${packageDir.name}",
                    )
                }
            } catch (error: Exception) {
                // A read-only pub cache (some build farms) cannot be edited;
                // keep the toolchain usable and let Gradle report its own
                // error if the installed plugin still trips AGP 9.
                logger.warn("settings.gradle.kts: could not patch ${packageDir.name}: $error")
            }
        }
}
