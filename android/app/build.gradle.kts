/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

import java.io.ByteArrayInputStream
import java.io.File
import java.nio.file.Files
import java.util.Properties
import java.util.zip.ZipInputStream
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing configuration lookup order:
// 1. Gradle property `piq.keystore.properties`
// 2. Environment variable `PIQ_KEYSTORE_PROPERTIES`
// 3. Repository root `../keystore.properties` (gitignored)
// 4. Android root `keystore.properties` (gitignored)
// Release builds fail closed if signing credentials are missing (never falls back to debug key).
val releaseTaskPattern = Regex("(?i)(assemble|bundle|install|package|sign|validate|lintVital)\\w*[Rr]elease")
val umbrellaTasks = setOf("assemble", "build", "check")
val releaseRequested = gradle.startParameter.taskNames.any { requested ->
    val simpleName = requested.substringAfterLast(':').removeSurrounding("'\"")
    releaseTaskPattern.containsMatchIn(requested) || simpleName.lowercase() in umbrellaTasks
}

val explicitKeystoreProps: String? =
    providers.gradleProperty("piq.keystore.properties").orNull?.trim()?.takeIf { it.isNotEmpty() }
        ?: System.getenv("PIQ_KEYSTORE_PROPERTIES")?.trim()?.takeIf { it.isNotEmpty() }
val keystorePropsFile: File? = explicitKeystoreProps?.let(::File)
    ?: rootProject.file("../keystore.properties").takeIf { it.isFile }
    ?: rootProject.file("keystore.properties").takeIf { it.isFile }

if (explicitKeystoreProps != null && keystorePropsFile?.isFile != true) {
    throw GradleException(
        "Release signing properties file not found at '$explicitKeystoreProps'. " +
            "Point to a valid keystore.properties file or unset the override.",
    )
}

val keystoreProps = Properties().apply {
    keystorePropsFile?.inputStream()?.use { load(it) }
}

val keystoreFields = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    .associateWith { keystoreProps.getProperty(it)?.trim() }

val rawStoreFile = keystoreFields["storeFile"].orEmpty()
val resolvedStoreFile: File? = if (rawStoreFile.isBlank()) {
    null
} else {
    val candidate = File(rawStoreFile)
    if (candidate.isAbsolute) {
        candidate
    } else {
        keystorePropsFile?.parentFile?.resolve(rawStoreFile)?.takeIf { it.isFile }
            ?: rootProject.file(rawStoreFile).takeIf { it.isFile }
            ?: project.file(rawStoreFile)
    }
}

val keystoreReady = keystorePropsFile?.isFile == true &&
    keystoreFields.values.all { !it.isNullOrBlank() } &&
    resolvedStoreFile?.isFile == true

if (releaseRequested && !keystoreReady) {
    val reasons = when {
        keystorePropsFile == null ->
            "No keystore.properties found via -Ppiq.keystore.properties, PIQ_KEYSTORE_PROPERTIES, ../keystore.properties, or keystore.properties"
        !keystorePropsFile.isFile -> "keystore.properties does not exist: ${keystorePropsFile.path}"
        keystoreFields.values.any { it.isNullOrBlank() } ->
            "keystore.properties is missing required fields: " +
                keystoreFields.filterValues { it.isNullOrBlank() }.keys.joinToString(", ")
        else -> "Configured storeFile does not exist: ${keystoreFields["storeFile"]}"
    }
    throw GradleException(
        "Release build requires valid signing credentials ($reasons). " +
            "Fallback to debug signing is disabled.",
    )
}

// Guard against abbreviated Gradle release tasks (e.g. `assembleR` / `aR`).
val releaseArtifactTask = Regex("(?i)^(assemble|bundle|install|package|sign|validate|lintVital)\\w*release")
tasks.matching { releaseArtifactTask.matches(it.name) }.configureEach {
    doFirst {
        if (!keystoreReady) {
            throw GradleException(
                "Release task '${this.name}' aborted: signing credentials are not configured. " +
                    "Provide -Ppiq.keystore.properties or PIQ_KEYSTORE_PROPERTIES.",
            )
        }
    }
}

android {
    namespace = "io.github.yui0818.periodiq"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    signingConfigs {
        if (keystoreReady) {
            create("release") {
                storeFile = resolvedStoreFile
                storePassword = keystoreFields["storePassword"]
                keyAlias = keystoreFields["keyAlias"]
                keyPassword = keystoreFields["keyPassword"]
            }
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.yui0818.periodiq"
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildFeatures {
        resValues = true
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            resValue("string", "app_name", "PeriodIQ Debug")
        }
        maybeCreate("profile").apply {
            applicationIdSuffix = ".profile"
            resValue("string", "app_name", "PeriodIQ Profile")
        }
        release {
            resValue("string", "app_name", "PeriodIQ")
            isDebuggable = false
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            signingConfig = signingConfigs.findByName("release")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.activity:activity:1.8.1")
    implementation("androidx.webkit:webkit:1.14.0")
}

// --- Privacy Gate v2 (Rules 1-8 + Rule 9 Release Manifest & APK Binary Audit) ---

val dataSuffixRegex = Regex("""\.(db|db-wal|db-shm|db-journal|sqlite|sqlite3|bak)$""", RegexOption.IGNORE_CASE)
val backupKeysets = listOf(
    listOf("\"period_start\"", "\"predicted_date\"", "\"model_params\"").map { it.toByteArray(Charsets.UTF_8) },
    listOf("\"cycles\"", "\"predictions\"", "\"exported_at\"").map { it.toByteArray(Charsets.UTF_8) },
)
val backupKeysetNames = listOf(
    "period_start+predicted_date+model_params",
    "cycles+predictions+exported_at",
)

data class PrivacyScanTarget(
    val root: File,
    val fileFilter: ((File) -> Boolean)? = null,
)

fun containsBytes(haystack: ByteArray, needle: ByteArray): Boolean {
    if (needle.isEmpty() || haystack.size < needle.size) return false
    outer@ for (i in 0..(haystack.size - needle.size)) {
        for (j in needle.indices) {
            if (haystack[i + j] != needle[j]) continue@outer
        }
        return true
    }
    return false
}

fun classifyBytes(name: String, blob: ByteArray): String? {
    if (dataSuffixRegex.containsMatchIn(name)) {
        return "data file suffix"
    }
    for (i in backupKeysets.indices) {
        if (backupKeysets[i].all { key -> containsBytes(blob, key) }) {
            return "backup keyset #${i + 1} (${backupKeysetNames[i]})"
        }
    }
    return null
}

fun scanZipContainer(containerPath: String, blob: ByteArray): List<String> {
    if (blob.size < 2 || blob[0] != 'P'.code.toByte() || blob[1] != 'K'.code.toByte()) {
        return emptyList()
    }
    val hits = mutableListOf<String>()
    try {
        ZipInputStream(ByteArrayInputStream(blob)).use { zis ->
            while (true) {
                val entry = zis.nextEntry ?: break
                if (!entry.isDirectory) {
                    val data = zis.readBytes()
                    val reason = classifyBytes(entry.name, data)
                    if (reason != null) {
                        hits.add("$containerPath!${entry.name} ($reason)")
                    }
                    if (data.size >= 2 && data[0] == 'P'.code.toByte() && data[1] == 'K'.code.toByte()) {
                        hits.addAll(scanZipContainer("$containerPath!${entry.name}", data))
                    }
                }
                zis.closeEntry()
            }
        }
    } catch (ex: Exception) {
        hits.add("$containerPath (unparsable zip container: ${ex.message})")
    }
    return hits
}

fun runPrivacyGate(scanTargets: List<PrivacyScanTarget>, label: String) {
    var totalScanned = 0
    val hits = mutableListOf<String>()

    for (target in scanTargets) {
        val root = target.root
        if (!root.isDirectory) {
            logger.lifecycle("[$label] SCAN ${root.path} -> absent")
            continue
        }
        var dirScanned = 0
        root.walkTopDown().forEach { entry ->
            if (entry == root) return@forEach
            val isSymlink = Files.isSymbolicLink(entry.toPath())
            if (isSymlink) {
                dirScanned++
                hits.add("${entry.path} (symbolic link not allowed in packaged assets)")
                return@forEach
            }
            if (!entry.isFile) return@forEach
            if (target.fileFilter != null && !target.fileFilter.invoke(entry)) {
                return@forEach
            }
            dirScanned++
            if (dataSuffixRegex.containsMatchIn(entry.name)) {
                hits.add("${entry.path} (data file suffix)")
                return@forEach
            }
            val bytes = try {
                entry.readBytes()
            } catch (ex: Exception) {
                hits.add("${entry.path} (unreadable file: ${ex.message})")
                return@forEach
            }
            if (bytes.size >= 2 && bytes[0] == 'P'.code.toByte() && bytes[1] == 'K'.code.toByte()) {
                hits.addAll(scanZipContainer(entry.path, bytes))
            } else {
                val reason = classifyBytes(entry.name, bytes)
                if (reason != null) {
                    hits.add("${entry.path} ($reason)")
                }
            }
        }
        totalScanned += dirScanned
        logger.lifecycle("[$label] SCAN ${root.path} -> scanned=$dirScanned")
    }

    if (totalScanned == 0) {
        throw GradleException(
            "[$label] FAIL: no files scanned across targets (${scanTargets.joinToString { it.root.path }}).",
        )
    }
    if (hits.isNotEmpty()) {
        throw GradleException(
            "[$label] FAIL: detected ${hits.size} prohibited user-data artifact(s) in build outputs:\n" +
                hits.joinToString("\n") { "  - $it" },
        )
    }
    logger.lifecycle("[$label] PASS scanned=$totalScanned hits=0")
}

fun execAapt2(aapt2File: File, vararg args: String): String {
    val cmd = listOf(aapt2File.absolutePath) + args.toList()
    val proc = ProcessBuilder(cmd)
        .redirectErrorStream(true)
        .start()
    val output = proc.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
    val exitCode = proc.waitFor()
    if (exitCode != 0) {
        throw GradleException(
            "[privacyGatePackagedRelease] FAIL: aapt2 exited with $exitCode for '${cmd.joinToString(" ")}':\n$output",
        )
    }
    return output
}

fun runReleaseManifestAndApkAudit(
    mergedManifestDir: File,
    releaseApkDirs: List<PrivacyScanTarget>,
    releaseBundleDir: File,
    sdkDir: File,
    buildToolsVersion: String,
) {
    val label = "privacyGatePackagedRelease/Rule9"

    // Rule 9a: Merged Release Manifest XML Audit
    if (!mergedManifestDir.isDirectory) {
        throw GradleException(
            "[$label] FAIL: merged release manifest directory not found at ${mergedManifestDir.path}",
        )
    }
    val mergedManifests = mergedManifestDir.walkTopDown()
        .filter { it.isFile && it.name == "AndroidManifest.xml" }
        .toList()
    if (mergedManifests.isEmpty()) {
        throw GradleException(
            "[$label] FAIL: no merged AndroidManifest.xml found under ${mergedManifestDir.path}",
        )
    }
    for (manifest in mergedManifests) {
        val xml = manifest.readText(Charsets.UTF_8)
        if (xml.contains("android.permission.INTERNET")) {
            throw GradleException(
                "[$label] FAIL: merged release manifest '${manifest.path}' declares android.permission.INTERNET.",
            )
        }
        if (!xml.contains("android:allowBackup=\"false\"") || xml.contains("android:allowBackup=\"true\"")) {
            throw GradleException(
                "[$label] FAIL: merged release manifest '${manifest.path}' must enforce android:allowBackup=\"false\".",
            )
        }
        if (xml.contains("android:debuggable=\"true\"")) {
            throw GradleException(
                "[$label] FAIL: merged release manifest '${manifest.path}' has android:debuggable=\"true\".",
            )
        }
        logger.lifecycle("[$label] PASS merged manifest audit: ${manifest.path}")
    }

    // Rule 9b: Built Release APK / AAB & aapt2 Binary Audit
    val releaseApks = releaseApkDirs.flatMap { target ->
        if (!target.root.isDirectory) {
            emptyList()
        } else {
            target.root.walkTopDown()
                .filter { f ->
                    f.isFile &&
                        f.name.endsWith(".apk", ignoreCase = true) &&
                        (target.fileFilter == null || target.fileFilter.invoke(f))
                }
                .toList()
        }
    }.distinctBy { it.canonicalPath }

    val releaseAabs = if (releaseBundleDir.isDirectory) {
        releaseBundleDir.walkTopDown()
            .filter { it.isFile && it.name.endsWith(".aab", ignoreCase = true) }
            .toList()
    } else {
        emptyList()
    }

    if (releaseApks.isEmpty() && releaseAabs.isEmpty()) {
        throw GradleException(
            "[$label] FAIL: no built release APK or AAB found to audit.",
        )
    }

    if (releaseApks.isNotEmpty()) {
        val isWindows = System.getProperty("os.name").lowercase().contains("win")
        val aapt2Name = if (isWindows) "aapt2.exe" else "aapt2"
        val aapt2File = File(sdkDir, "build-tools/$buildToolsVersion/$aapt2Name")
        if (!aapt2File.isFile) {
            throw GradleException("[$label] FAIL: aapt2 binary not found at ${aapt2File.path}")
        }

        val allowBackupFalseRegex = Regex(
            """allowBackup(?:\([^)]*\))?=(?:\(type\s+0x[0-9a-f]+\))?"?(0x0|false)"?(?:\s|$)""",
            RegexOption.IGNORE_CASE,
        )
        val debuggableTrueRegex = Regex(
            """debuggable(?:\([^)]*\))?=(?:\(type\s+0x[0-9a-f]+\))?"?(0xffffffff|0x1|true)"?(?:\s|$)""",
            RegexOption.IGNORE_CASE,
        )

        for (apk in releaseApks) {
            val permsOut = execAapt2(aapt2File, "dump", "permissions", apk.absolutePath)
            if (permsOut.contains("android.permission.INTERNET")) {
                throw GradleException(
                    "[$label] FAIL: release APK '${apk.path}' exposes android.permission.INTERNET in aapt2 dump permissions.",
                )
            }

            val xmlTreeOut = execAapt2(aapt2File, "dump", "xmltree", apk.absolutePath, "--file", "AndroidManifest.xml")
            if (xmlTreeOut.contains("android.permission.INTERNET")) {
                throw GradleException(
                    "[$label] FAIL: release APK '${apk.path}' exposes android.permission.INTERNET in AndroidManifest.xml.",
                )
            }

            val allowBackupLines = xmlTreeOut.lineSequence()
                .filter { it.contains("allowBackup", ignoreCase = true) }
                .toList()
            if (allowBackupLines.isEmpty() || allowBackupLines.any { !allowBackupFalseRegex.containsMatchIn(it) }) {
                throw GradleException(
                    "[$label] FAIL: release APK '${apk.path}' must have allowBackup=false in AndroidManifest.xml (found: $allowBackupLines).",
                )
            }

            val debuggableLines = xmlTreeOut.lineSequence()
                .filter { it.contains("debuggable", ignoreCase = true) }
                .toList()
            if (debuggableLines.any { debuggableTrueRegex.containsMatchIn(it) }) {
                throw GradleException(
                    "[$label] FAIL: release APK '${apk.path}' has debuggable=true in AndroidManifest.xml (found: $debuggableLines).",
                )
            }

            logger.lifecycle("[$label] PASS aapt2 binary audit: ${apk.path}")
        }
    }
}

val privacyGateDebug = tasks.register("privacyGateDebug") {
    group = "verification"
    description = "Pre-build Privacy Gate v2 (Rules 1-8) for Debug sources and assets."
    val mainAssetsDir = project.file("src/main/assets")
    val mainResDir = project.file("src/main/res")
    val intermediateAssetsDir = layout.buildDirectory.dir("intermediates/assets/debug")
    val repoAssetsDir = rootProject.file("../assets")
    val webFrontendDir = rootProject.file("../web_frontend")
    doLast {
        runPrivacyGate(
            listOf(
                PrivacyScanTarget(mainAssetsDir),
                PrivacyScanTarget(mainResDir),
                PrivacyScanTarget(intermediateAssetsDir.get().asFile),
                PrivacyScanTarget(repoAssetsDir),
                PrivacyScanTarget(webFrontendDir),
            ),
            "privacyGateDebug",
        )
    }
}

val privacyGateRelease = tasks.register("privacyGateRelease") {
    group = "verification"
    description = "Pre-build Privacy Gate v2 (Rules 1-8) for Release sources and assets."
    val mainAssetsDir = project.file("src/main/assets")
    val mainResDir = project.file("src/main/res")
    val intermediateAssetsDir = layout.buildDirectory.dir("intermediates/assets/release")
    val repoAssetsDir = rootProject.file("../assets")
    val webFrontendDir = rootProject.file("../web_frontend")
    doLast {
        runPrivacyGate(
            listOf(
                PrivacyScanTarget(mainAssetsDir),
                PrivacyScanTarget(mainResDir),
                PrivacyScanTarget(intermediateAssetsDir.get().asFile),
                PrivacyScanTarget(repoAssetsDir),
                PrivacyScanTarget(webFrontendDir),
            ),
            "privacyGateRelease",
        )
    }
}

val privacyGatePackagedDebug = tasks.register("privacyGatePackagedDebug") {
    group = "verification"
    description = "Post-package Privacy Gate v2 (Rules 1-8 only) for Debug assets and APKs."
    mustRunAfter(tasks.matching { it.name == "assembleDebug" })
    val intermediateAssetsDir = layout.buildDirectory.dir("intermediates/assets/debug")
    val apkDebugDir = layout.buildDirectory.dir("outputs/apk/debug")
    val flutterApkDir = layout.buildDirectory.dir("outputs/flutter-apk")
    doLast {
        runPrivacyGate(
            listOf(
                PrivacyScanTarget(intermediateAssetsDir.get().asFile),
                PrivacyScanTarget(apkDebugDir.get().asFile),
                PrivacyScanTarget(flutterApkDir.get().asFile) { file ->
                    file.name.contains("debug", ignoreCase = true) && file.name.endsWith(".apk", ignoreCase = true)
                },
            ),
            "privacyGatePackagedDebug",
        )
    }
}

val privacyGatePackagedRelease = tasks.register("privacyGatePackagedRelease") {
    group = "verification"
    description = "Post-package Privacy Gate v2 (Rules 1-8 + Rule 9 Manifest/APK audit) for Release."
    mustRunAfter(tasks.matching { it.name in setOf("assembleRelease", "bundleRelease") })
    val intermediateAssetsDir = layout.buildDirectory.dir("intermediates/assets/release")
    val apkReleaseDir = layout.buildDirectory.dir("outputs/apk/release")
    val flutterApkDir = layout.buildDirectory.dir("outputs/flutter-apk")
    val bundleReleaseDir = layout.buildDirectory.dir("outputs/bundle/release")
    val mergedManifestDir = layout.buildDirectory.dir("intermediates/merged_manifests/release")
    val sdkDirProvider = providers.provider { android.sdkDirectory }
    val buildToolsVerProvider = providers.provider { android.buildToolsVersion }
    doLast {
        val flutterReleaseFilter: (File) -> Boolean = { file ->
            file.name.contains("release", ignoreCase = true) && file.name.endsWith(".apk", ignoreCase = true)
        }
        runPrivacyGate(
            listOf(
                PrivacyScanTarget(intermediateAssetsDir.get().asFile),
                PrivacyScanTarget(apkReleaseDir.get().asFile),
                PrivacyScanTarget(flutterApkDir.get().asFile, flutterReleaseFilter),
                PrivacyScanTarget(bundleReleaseDir.get().asFile),
            ),
            "privacyGatePackagedRelease",
        )
        runReleaseManifestAndApkAudit(
            mergedManifestDir = mergedManifestDir.get().asFile,
            releaseApkDirs = listOf(
                PrivacyScanTarget(apkReleaseDir.get().asFile),
                PrivacyScanTarget(flutterApkDir.get().asFile, flutterReleaseFilter),
            ),
            releaseBundleDir = bundleReleaseDir.get().asFile,
            sdkDir = sdkDirProvider.get(),
            buildToolsVersion = buildToolsVerProvider.get(),
        )
    }
}

tasks.matching { it.name == "preDebugBuild" }.configureEach {
    dependsOn(privacyGateDebug)
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(privacyGateRelease)
}

tasks.matching { t ->
    t.name in setOf("assembleDebug", "packageDebug")
}.configureEach {
    finalizedBy(privacyGatePackagedDebug)
}

tasks.matching { t ->
    t.name in setOf("assembleRelease", "bundleRelease", "packageRelease")
}.configureEach {
    finalizedBy(privacyGatePackagedRelease)
}
