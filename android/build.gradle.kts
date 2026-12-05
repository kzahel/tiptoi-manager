plugins {
    id("com.android.application") version "9.4.1" apply false
    // Must match the Kotlin Gradle plugin bundled with AGP 9.4.1 (built-in Kotlin 2.2.10).
    id("org.jetbrains.kotlin.plugin.compose") version "2.2.10" apply false
}
