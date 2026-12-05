# Third-party notices

Project-authored application code is MIT licensed. The Gradle wrapper scripts
and JAR are generated Gradle tooling, copyright their respective authors and
licensed under Apache License 2.0; see [the license](android/gradle/LICENSE).
They are build tooling, not copied application logic from the reference apps.

The app's Kotlin standard library is Apache-2.0 licensed by JetBrains and
contributors. Android is provided by the device/platform. JUnit 4.13.2 is
EPL-1.0 licensed and is used only for development tests. PyYAML is MIT licensed
and is used only for the reference-checkout helper.

The native navigation uses AndroidX DrawerLayout 1.2.0, Activity 1.13.0 and
their AndroidX support dependencies, licensed under Apache-2.0 by the Android
Open Source Project and contributors. The M3 interface uses Jetpack Compose
(Compose BOM 2026.06.01: UI 1.11.4, Material 3 1.4.0) and Activity Compose
1.13.0, also Apache-2.0 by the Android Open Source Project, with their
Apache-2.0 support libraries: kotlinx.coroutines and kotlinx.serialization
(JetBrains), JetBrains annotations, JSpecify and Guava ListenableFuture.
Compose UI testing and AndroidX Test Runner ship in the test APK. The Compose
test manifest and UI tooling are debug-only. These AndroidX artifacts use
Apache-2.0. The Kotlin Compose compiler plugin is Apache-2.0 build tooling.
Runtime notices and the Apache license are bundled in the APK and accessible
from Help & about.

Reference checkouts retain their own licenses and are not bundled in the APK.

jsoup 1.23.2 is MIT licensed by Jonathan Hedley and contributors. Unmodified
OpenJDK support from desugar_jdk_libs_nio 2.1.5 uses GPL-2.0 with the Classpath
exception; its sources are available from Google at
https://github.com/google/desugar_jdk_libs. Both license texts and notices are
bundled in the APK. JSON-java 20260814 is public domain and is used only in
development tests; Android supplies the runtime JSON APIs.
Ravensburger's catalog and content are fetched from their servers at the user's
request. No book audio, artwork, firmware or other Ravensburger content is
redistributed in the repository or APK.
