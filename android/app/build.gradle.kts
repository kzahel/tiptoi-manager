import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

val local = Properties().apply {
    rootProject.file("local.properties").takeIf { it.exists() }?.reader()?.use { load(it) }
}
val previewDirectory = providers.environmentVariable("TIPTOI_PREVIEW_SIGNING_DIR").orNull
    ?: local.getProperty("previewSigningDir")
val releaseDirectory = providers.environmentVariable("PEN_LIBRARY_RELEASE_SIGNING_DIR").orNull
    ?: local.getProperty("releaseSigningDir")
val catalogClientFile = providers.environmentVariable("TIPTOI_CATALOG_CLIENT_FILE").orNull
    ?: local.getProperty("catalogClientFile")
val catalogClient = Properties().apply {
    catalogClientFile?.let { file(it).reader().use { reader -> load(reader) } }
}
fun quoted(value: String): String = "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n").replace("\r", "\\r") + "\""

android {
    namespace = "io.github.kzahel.tiptoimanager"
    compileSdk = 36
    bundle { language { enableSplit = false } }
    buildFeatures {
        buildConfig = true
        compose = true
    }
    defaultConfig {
        applicationId = "io.github.kzahel.tiptoimanager"
        minSdk = 26
        targetSdk = 36
        versionCode = providers.environmentVariable("TIPTOI_VERSION_CODE").orElse("1").get().toInt()
        versionName = "0.3.0"
        testInstrumentationRunner = "io.github.kzahel.tiptoimanager.UsbSmokeInstrumentation"
        buildConfigField("String", "CATALOG_CLIENT_ID", quoted(catalogClient.getProperty("client.id", "")))
        buildConfigField("String", "CATALOG_CLIENT_SECRET", quoted(catalogClient.getProperty("client.secret", "")))
    }
    if (previewDirectory != null) signingConfigs.create("preview") {
        storeFile = file("$previewDirectory/preview.jks")
        storePassword = file("$previewDirectory/password.secret").readText().trim()
        keyAlias = "preview"
        keyPassword = storePassword
    }
    if (releaseDirectory != null) signingConfigs.create("production") {
        storeFile = file("$releaseDirectory/upload.jks")
        storePassword = file("$releaseDirectory/password.secret").readText().trim()
        keyAlias = "upload"
        keyPassword = storePassword
    }
    buildTypes {
      getByName("release") {
        isMinifyEnabled = false
        if (releaseDirectory != null) signingConfig = signingConfigs.getByName("production")
      }
      getByName("debug") {
        applicationIdSuffix = ".debug"
        if (previewDirectory != null) signingConfig = signingConfigs.getByName("preview")
    } }
    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    sourceSets["main"].assets.directories.add(rootProject.file("licenses").path)
}
dependencies {
    val composeBom = platform("androidx.compose:compose-bom:2026.06.01")
    implementation(composeBom)
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-graphics")
    implementation("androidx.compose.material3:material3")
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.drawerlayout:drawerlayout:1.2.0")
    implementation("androidx.exifinterface:exifinterface:1.4.2")
    implementation("androidx.activity:activity:1.13.0")
    implementation("org.jsoup:jsoup:1.23.2")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs_nio:2.1.5")
    testImplementation("junit:junit:4.13.2")
    androidTestImplementation(composeBom)
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    androidTestImplementation("androidx.test:runner:1.7.0")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
    debugImplementation("androidx.compose.ui:ui-tooling")
    testImplementation("org.json:json:20260814")
}
// The androidTest manifest declares a second runner (AndroidJUnitRunner for Compose UI tests)
// beside the default UsbSmokeInstrumentation; it needs the tested app's ID as its target.
androidComponents {
    onVariants { variant ->
        variant.androidTest?.manifestPlaceholders?.put("testedApplicationId", variant.applicationId)
    }
}
