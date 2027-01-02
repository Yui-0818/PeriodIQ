/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

import groovy.json.JsonSlurper
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.StringReader
import java.nio.file.Files
import java.util.Properties
import java.util.zip.ZipInputStream
import javax.xml.XMLConstants
import javax.xml.parsers.DocumentBuilderFactory
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.w3c.dom.Document
import org.w3c.dom.Element
import org.xml.sax.InputSource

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
val umbrellaTasks = setOf("assemble", "build", "check", "bundle")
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

// Guard against abbreviated Gradle release tasks (e.g. `assembleR` / `aR`) and suffixed tasks (e.g. `packageReleaseUniversalApk`).
val releaseArtifactTask = Regex("(?i)^(assemble|bundle|install|package|sign|validate|lintVital)\\w*release.*")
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
                // TRD-007: v2 (API 26+) + v3 (key rotation readiness); v1 disabled.
                enableV1Signing = false
                enableV2Signing = true
                enableV3Signing = true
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
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildFeatures {
        resValues = true
    }

    packaging {
        // Explicit 16KB page alignment / zero-copy native library packaging (V4-D13, TRD-014).
        jniLibs {
            useLegacyPackaging = false
        }
        resources {
            excludes += setOf(
                "/DebugProbesKt.bin",
                "DebugProbesKt.bin",
                "META-INF/version-control-info.textproto",
            )
        }
    }

    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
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
            vcsInfo {
                include = false
            }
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
    testImplementation("junit:junit:4.13.2")
}

// --- Privacy Gate v3 (Single-source policy: ../tool/ci/privacy_gate_policy.json) ---

@Suppress("UNCHECKED_CAST")
data class AndroidPrivacyPolicy(
    val applicationId: String,
    val permissionAllowlist: Set<String>,
    val requiredAppAttributes: Map<String, String>,
    val requiredNonExportedComponents: List<String>,
    val requiredExcludedBackupDomains: Set<String>,
    val forbiddenArchiveEntries: Set<String>,
    val forbiddenExactNamesLower: Set<String>,
    val forbiddenExtensionsLower: Set<String>,
    val maxArchiveUncompressedBytes: Long,
    val bundledNoticeAssetPath: String,
    val noticeMandatoryTokens: List<String>,
)

@Suppress("UNCHECKED_CAST")
fun loadAndroidPrivacyPolicy(policyFile: File): AndroidPrivacyPolicy {
    if (!policyFile.isFile) {
        throw GradleException("Privacy Gate v3 policy file missing: ${policyFile.path}")
    }
    val root = JsonSlurper().parse(policyFile) as Map<String, Any?>
    val androidMap = root["android"] as Map<String, Any?>
    val forbiddenMap = root["forbiddenFiles"] as Map<String, Any?>
    val noticesMap = root["notices"] as Map<String, Any?>
    val appId = androidMap["applicationId"] as String
    val perms = (androidMap["permissionAllowlist"] as List<String>)
        .map { it.replace("\${applicationId}", appId) }
        .toSet()
    val reqAttrs = (androidMap["requiredApplicationAttributes"] as Map<String, String>)
    val reqComponents = (androidMap["requiredNonExportedComponents"] as List<String>)
    val reqDomains = (androidMap["requiredExcludedBackupDomains"] as List<String>).toSet()
    val forbiddenEntries = (androidMap["forbiddenArchiveEntries"] as List<String>).toSet()
    val exactNames = (forbiddenMap["exactNamesLowercase"] as List<String>).map { it.lowercase() }.toSet()
    val exts = (forbiddenMap["extensionsLowercase"] as List<String>).map { it.lowercase() }.toSet()
    val maxBytes = (forbiddenMap["archiveMaxUncompressedBytes"] as Number).toLong()
    val bundledNotice = noticesMap["bundledAssetPath"] as String
    val mandatoryTokens = (noticesMap["mandatoryTokens"] as List<String>)
    return AndroidPrivacyPolicy(
        applicationId = appId,
        permissionAllowlist = perms,
        requiredAppAttributes = reqAttrs,
        requiredNonExportedComponents = reqComponents,
        requiredExcludedBackupDomains = reqDomains,
        forbiddenArchiveEntries = forbiddenEntries,
        forbiddenExactNamesLower = exactNames,
        forbiddenExtensionsLower = exts,
        maxArchiveUncompressedBytes = maxBytes,
        bundledNoticeAssetPath = bundledNotice,
        noticeMandatoryTokens = mandatoryTokens,
    )
}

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
    val enforceRuntimeForbiddenNames: Boolean = true,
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

fun classifyBytes(
    name: String,
    blob: ByteArray,
    policy: AndroidPrivacyPolicy,
    enforceRuntimeForbiddenNames: Boolean,
): String? {
    val leafLower = name.substringAfterLast('/').substringAfterLast('\\').lowercase()
    if (dataSuffixRegex.containsMatchIn(leafLower)) {
        return "data file suffix"
    }
    if (enforceRuntimeForbiddenNames) {
        if (leafLower in policy.forbiddenExactNamesLower) {
            return "forbidden packaged filename ($leafLower)"
        }
        for (ext in policy.forbiddenExtensionsLower) {
            if (leafLower.endsWith(ext)) {
                return "forbidden packaged extension ($ext)"
            }
        }
    }
    for (i in backupKeysets.indices) {
        if (backupKeysets[i].all { key -> containsBytes(blob, key) }) {
            return "backup keyset #${i + 1} (${backupKeysetNames[i]})"
        }
    }
    return null
}

fun isZipSlipEntryPath(entryName: String): Boolean {
    val norm = entryName.replace('\\', '/')
    if (norm.startsWith("/") || Regex("^[A-Za-z]:").containsMatchIn(norm)) return true
    return norm.split('/').any { it == ".." }
}

fun scanZipContainer(
    containerPath: String,
    blob: ByteArray,
    policy: AndroidPrivacyPolicy,
    enforceRuntimeForbiddenNames: Boolean,
    isReleaseArtifact: Boolean,
): List<String> {
    if (blob.size < 2 || blob[0] != 'P'.code.toByte() || blob[1] != 'K'.code.toByte()) {
        return emptyList()
    }
    val hits = mutableListOf<String>()
    var totalUncompressed = 0L
    val forbiddenLower = policy.forbiddenArchiveEntries.map { it.lowercase() }.toSet()
    val readBuf = ByteArray(16 * 1024)
    try {
        ZipInputStream(ByteArrayInputStream(blob)).use { zis ->
            while (true) {
                val entry = zis.nextEntry ?: break
                val entryNorm = entry.name.replace('\\', '/')
                if (isZipSlipEntryPath(entryNorm)) {
                    hits.add("$containerPath!$entryNorm (zip-slip path traversal entry)")
                    zis.closeEntry()
                    continue
                }
                if (!entry.isDirectory) {
                    val entryLeafLower = entryNorm.substringAfterLast('/').lowercase()
                    if (isReleaseArtifact &&
                        (entryNorm.lowercase() in forbiddenLower || entryLeafLower in forbiddenLower)
                    ) {
                        hits.add("$containerPath!$entryNorm (forbidden release archive entry)")
                    }
                    // AND-011: bound uncompressed stream read BEFORE buffering to prevent zip-bomb OOM.
                    val out = ByteArrayOutputStream()
                    var entryBytes = 0L
                    while (true) {
                        val n = zis.read(readBuf)
                        if (n < 0) break
                        if (n == 0) continue
                        entryBytes += n.toLong()
                        if (totalUncompressed + entryBytes > policy.maxArchiveUncompressedBytes) {
                            hits.add("$containerPath (archive exceeds max uncompressed size cap)")
                            return hits
                        }
                        out.write(readBuf, 0, n)
                    }
                    val data = out.toByteArray()
                    totalUncompressed += entryBytes
                    val reason = classifyBytes(entryNorm, data, policy, enforceRuntimeForbiddenNames)
                    if (reason != null) {
                        hits.add("$containerPath!$entryNorm ($reason)")
                    }
                    if (data.size >= 2 && data[0] == 'P'.code.toByte() && data[1] == 'K'.code.toByte()) {
                        hits.addAll(
                            scanZipContainer(
                                "$containerPath!$entryNorm",
                                data,
                                policy,
                                enforceRuntimeForbiddenNames,
                                isReleaseArtifact = false,
                            ),
                        )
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

fun runPrivacyGate(
    scanTargets: List<PrivacyScanTarget>,
    policy: AndroidPrivacyPolicy,
    label: String,
    isReleaseArtifact: Boolean = false,
) {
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
            val lower = entry.name.lowercase()
            if (dataSuffixRegex.containsMatchIn(lower)) {
                hits.add("${entry.path} (data file suffix)")
                return@forEach
            }
            if (target.enforceRuntimeForbiddenNames && lower in policy.forbiddenExactNamesLower) {
                hits.add("${entry.path} (forbidden packaged filename: ${entry.name})")
                return@forEach
            }
            val bytes = try {
                entry.readBytes()
            } catch (ex: Exception) {
                hits.add("${entry.path} (unreadable file: ${ex.message})")
                return@forEach
            }
            if (bytes.size >= 2 && bytes[0] == 'P'.code.toByte() && bytes[1] == 'K'.code.toByte()) {
                hits.addAll(
                    scanZipContainer(
                        entry.path,
                        bytes,
                        policy,
                        target.enforceRuntimeForbiddenNames,
                        isReleaseArtifact = isReleaseArtifact &&
                            (entry.name.endsWith(".apk", ignoreCase = true) ||
                                entry.name.endsWith(".aab", ignoreCase = true)),
                    ),
                )
            } else {
                val reason = classifyBytes(entry.name, bytes, policy, target.enforceRuntimeForbiddenNames)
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
            "[$label] FAIL: detected ${hits.size} prohibited artifact(s) in build outputs:\n" +
                hits.joinToString("\n") { "  - $it" },
        )
    }
    logger.lifecycle("[$label] PASS scanned=$totalScanned hits=0")
}

fun parseSecureXml(xmlText: String, label: String): Document {
    val factory = DocumentBuilderFactory.newInstance().apply {
        isNamespaceAware = true
        isXIncludeAware = false
        setExpandEntityReferences(false)
        setFeature(XMLConstants.FEATURE_SECURE_PROCESSING, true)
        runCatching { setFeature("http://apache.org/xml/features/disallow-doctype-decl", true) }
        runCatching { setFeature("http://xml.org/sax/features/external-general-entities", false) }
        runCatching { setFeature("http://xml.org/sax/features/external-parameter-entities", false) }
    }
    return try {
        factory.newDocumentBuilder().parse(InputSource(StringReader(xmlText)))
    } catch (ex: Exception) {
        throw GradleException("[$label] FAIL: unable to parse XML: ${ex.message}")
    }
}

fun verifyManifestDom(xmlText: String, sourceLabel: String, policy: AndroidPrivacyPolicy, gateLabel: String) {
    val androidNs = "http://schemas.android.com/apk/res/android"
    val doc = parseSecureXml(xmlText, gateLabel)

    fun readAttr(el: Element, qualifiedName: String): String {
        val local = qualifiedName.substringAfter(':')
        return el.getAttributeNS(androidNs, local).ifEmpty { el.getAttribute(qualifiedName) }
    }

    val permTags = listOf("uses-permission", "uses-permission-sdk-23")
    var declaresCameraPermission = false
    for (tag in permTags) {
        val nodes = doc.getElementsByTagName(tag)
        for (i in 0 until nodes.length) {
            val el = nodes.item(i) as Element
            val perm = readAttr(el, "android:name")
            if (perm !in policy.permissionAllowlist) {
                throw GradleException(
                    "[$gateLabel] FAIL: $sourceLabel declares disallowed permission '$perm'.",
                )
            }
            if (perm == "android.permission.CAMERA") {
                declaresCameraPermission = true
            }
        }
    }

    val apps = doc.getElementsByTagName("application")
    if (apps.length != 1) {
        throw GradleException("[$gateLabel] FAIL: $sourceLabel must contain exactly 1 <application> element.")
    }
    val appEl = apps.item(0) as Element
    val debuggableVal = readAttr(appEl, "android:debuggable")
    if (debuggableVal.equals("true", ignoreCase = true)) {
        throw GradleException("[$gateLabel] FAIL: $sourceLabel has android:debuggable=\"true\".")
    }
    for ((attr, expected) in policy.requiredAppAttributes) {
        val actual = readAttr(appEl, attr)
        if (actual != expected) {
            throw GradleException(
                "[$gateLabel] FAIL: $sourceLabel <application> must set $attr=\"$expected\" (actual: '$actual').",
            )
        }
    }

    val componentTags = listOf("provider", "receiver", "service", "activity")
    for (requiredComp in policy.requiredNonExportedComponents) {
        val fqName = if (requiredComp.startsWith(".")) "${policy.applicationId}$requiredComp" else requiredComp
        var found = false
        for (tag in componentTags) {
            val nodes = doc.getElementsByTagName(tag)
            for (i in 0 until nodes.length) {
                val el = nodes.item(i) as Element
                val name = readAttr(el, "android:name")
                if (name == requiredComp || name == fqName) {
                    found = true
                    val exported = readAttr(el, "android:exported")
                    if (!exported.equals("false", ignoreCase = true)) {
                        throw GradleException(
                            "[$gateLabel] FAIL: $sourceLabel component '$name' must set android:exported=\"false\" (actual: '$exported').",
                        )
                    }
                }
            }
        }
        if (!found) {
            throw GradleException("[$gateLabel] FAIL: $sourceLabel missing component '$requiredComp'.")
        }
    }

    // AND-011: assert camera & camera.* <uses-feature> entries explicitly set android:required="false",
    // and when android.permission.CAMERA is declared, require both camera & camera.flash entries to exist.
    val optionalCameraFeatures = mutableSetOf<String>()
    val featureNodes = doc.getElementsByTagName("uses-feature")
    for (i in 0 until featureNodes.length) {
        val el = featureNodes.item(i) as Element
        val featName = readAttr(el, "android:name")
        if (featName == "android.hardware.camera" || featName.startsWith("android.hardware.camera.")) {
            val required = readAttr(el, "android:required")
            if (!required.equals("false", ignoreCase = true)) {
                throw GradleException(
                    "[$gateLabel] FAIL: $sourceLabel <uses-feature android:name=\"$featName\"> must set android:required=\"false\" (actual: '$required').",
                )
            }
            optionalCameraFeatures.add(featName)
        }
    }
    if (declaresCameraPermission) {
        val requiredOptionalFeatures = listOf("android.hardware.camera", "android.hardware.camera.flash")
        val missingFeatures = requiredOptionalFeatures.filterNot { it in optionalCameraFeatures }
        if (missingFeatures.isNotEmpty()) {
            throw GradleException(
                "[$gateLabel] FAIL: $sourceLabel declares android.permission.CAMERA but is missing required optional <uses-feature android:required=\"false\"> entries: $missingFeatures.",
            )
        }
    }
}

data class XmlTreeElement(
    val tag: String,
    val attrs: Map<String, String>,
)

fun parseAapt2XmlTreeElements(xmlTreeOut: String): List<XmlTreeElement> {
    val elemRegex = Regex("""^(\s*)E:\s*(\S+)""")
    val attrRegex = Regex("""^(\s*)A:\s*(?:[^\s=]+:)?([A-Za-z0-9_.-]+)(?:\([^)]*\))?=(.*)$""")
    val elements = mutableListOf<XmlTreeElement>()
    var curTag: String? = null
    var curIndent = -1
    var curAttrs = mutableMapOf<String, String>()
    var inDirectAttrs = false

    fun flushCurrent() {
        val tag = curTag ?: return
        elements.add(XmlTreeElement(tag, curAttrs))
        curTag = null
        curIndent = -1
        curAttrs = mutableMapOf()
        inDirectAttrs = false
    }

    for (line in xmlTreeOut.lineSequence()) {
        val eMatch = elemRegex.find(line)
        if (eMatch != null) {
            flushCurrent()
            curIndent = eMatch.groupValues[1].length
            curTag = eMatch.groupValues[2]
            curAttrs = mutableMapOf()
            inDirectAttrs = true
            continue
        }
        if (!inDirectAttrs) continue
        val aMatch = attrRegex.find(line)
        if (aMatch != null && aMatch.groupValues[1].length > curIndent) {
            val key = aMatch.groupValues[2]
            val value = aMatch.groupValues[3].trim()
            curAttrs[key] = value
        }
    }
    flushCurrent()
    return elements
}

fun extractXmlTreeStringValue(rawVal: String): String {
    val quoted = Regex(""""([^"]*)"""").find(rawVal)
    return quoted?.groupValues?.get(1) ?: rawVal
}

fun isXmlTreeFalse(rawVal: String?): Boolean {
    if (rawVal == null) return false
    return Regex("""^(?:\(type\s+0x[0-9a-f]+\))?"?(0x0|false)"?(?:\s|$)""", RegexOption.IGNORE_CASE)
        .containsMatchIn(rawVal.trim())
}

fun isXmlTreeTrue(rawVal: String?): Boolean {
    if (rawVal == null) return false
    return Regex("""^(?:\(type\s+0x[0-9a-f]+\))?"?(0xffffffff|0x1|true)"?(?:\s|$)""", RegexOption.IGNORE_CASE)
        .containsMatchIn(rawVal.trim())
}

fun verifyBackupXmlFile(
    xmlFile: File,
    requiredSections: List<String>,
    requiredDomains: Set<String>,
    gateLabel: String,
) {
    if (!xmlFile.isFile) {
        throw GradleException("[$gateLabel] FAIL: missing backup exclusion XML: ${xmlFile.path}")
    }
    val doc = parseSecureXml(xmlFile.readText(Charsets.UTF_8), gateLabel)
    if (doc.getElementsByTagName("include").length > 0) {
        throw GradleException("[$gateLabel] FAIL: ${xmlFile.name} must not contain any <include> tag.")
    }
    for (section in requiredSections) {
        val secNodes = doc.getElementsByTagName(section)
        if (secNodes.length != 1) {
            throw GradleException("[$gateLabel] FAIL: ${xmlFile.name} must contain exactly 1 <$section> block.")
        }
        val secEl = secNodes.item(0) as Element
        val excludeNodes = secEl.getElementsByTagName("exclude")
        val excludedDomains = mutableSetOf<String>()
        for (i in 0 until excludeNodes.length) {
            val exEl = excludeNodes.item(i) as Element
            val dom = exEl.getAttribute("domain")
            val path = exEl.getAttribute("path")
            if (dom.isNotEmpty() && (path.isEmpty() || path == ".")) {
                excludedDomains.add(dom)
            }
        }
        val missing = requiredDomains - excludedDomains
        if (missing.isNotEmpty()) {
            throw GradleException(
                "[$gateLabel] FAIL: ${xmlFile.name} <$section> missing <exclude path=\".\"/> for domains: $missing",
            )
        }
    }
}

fun verifyNoticesInsideArchive(
    archiveFile: File,
    policy: AndroidPrivacyPolicy,
    gateLabel: String,
) {
    val expectedSuffix = policy.bundledNoticeAssetPath.replace('\\', '/').lowercase()
    var noticeText: String? = null
    val forbiddenLower = policy.forbiddenArchiveEntries.map { it.lowercase() }.toSet()
    archiveFile.inputStream().use { fis ->
        ZipInputStream(fis).use { zis ->
            while (true) {
                val entry = zis.nextEntry ?: break
                if (!entry.isDirectory) {
                    val norm = entry.name.replace('\\', '/')
                    val normLower = norm.lowercase()
                    val leafLower = normLower.substringAfterLast('/')
                    if (isZipSlipEntryPath(norm)) {
                        throw GradleException(
                            "[$gateLabel] FAIL: '${archiveFile.name}' contains zip-slip entry '$norm'.",
                        )
                    }
                    if (normLower in forbiddenLower || leafLower in forbiddenLower) {
                        throw GradleException(
                            "[$gateLabel] FAIL: '${archiveFile.name}' contains forbidden entry '$norm'.",
                        )
                    }
                    if (normLower.endsWith(expectedSuffix)) {
                        val out = ByteArrayOutputStream()
                        val buf = ByteArray(16 * 1024)
                        var total = 0L
                        while (true) {
                            val n = zis.read(buf)
                            if (n < 0) break
                            if (n == 0) continue
                            total += n.toLong()
                            if (total > 4L * 1024L * 1024L) {
                                throw GradleException(
                                    "[$gateLabel] FAIL: '${archiveFile.name}' notice entry exceeds 4 MiB cap.",
                                )
                            }
                            out.write(buf, 0, n)
                        }
                        noticeText = out.toByteArray().toString(Charsets.UTF_8)
                    }
                }
                zis.closeEntry()
            }
        }
    }
    if (noticeText == null) {
        throw GradleException(
            "[$gateLabel] FAIL: '${archiveFile.name}' is missing bundled '${policy.bundledNoticeAssetPath}'.",
        )
    }
    for (token in policy.noticeMandatoryTokens) {
        if (!noticeText!!.contains(token)) {
            throw GradleException(
                "[$gateLabel] FAIL: '${archiveFile.name}' ${policy.bundledNoticeAssetPath} missing token '$token'.",
            )
        }
    }
}

fun execTool(cmd: List<String>, gateLabel: String): String {
    val proc = ProcessBuilder(cmd)
        .redirectErrorStream(true)
        .start()
    val output = proc.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
    val exitCode = proc.waitFor()
    if (exitCode != 0) {
        throw GradleException(
            "[$gateLabel] FAIL: command exited with $exitCode (${cmd.joinToString(" ")}):\n$output",
        )
    }
    return output
}

fun findBundletoolCommand(explicitJar: String?): List<String>? {
    if (!explicitJar.isNullOrBlank()) {
        val jar = File(explicitJar)
        if (!jar.isFile) {
            return null
        }
        return listOf("java", "-jar", jar.absolutePath)
    }
    val pathEnv = System.getenv("PATH").orEmpty()
    val sep = File.pathSeparatorChar
    val isWindows = System.getProperty("os.name").lowercase().contains("win")
    val candidates = if (isWindows) listOf("bundletool.bat", "bundletool.exe", "bundletool") else listOf("bundletool")
    for (dir in pathEnv.split(sep)) {
        if (dir.isBlank()) continue
        for (name in candidates) {
            val f = File(dir, name)
            if (f.isFile) {
                return listOf(f.absolutePath)
            }
        }
    }
    return null
}

fun runReleaseManifestAndArtifactAudit(
    mergedManifestDir: File,
    mainResXmlDir: File,
    releaseApkDirs: List<PrivacyScanTarget>,
    releaseBundleDir: File,
    sdkDir: File,
    buildToolsVersion: String,
    explicitBundletoolJar: String?,
    policy: AndroidPrivacyPolicy,
) {
    val label = "privacyGatePackagedRelease/Rule9"

    // Rule 9a: Verify D2D & full-backup exclusion XMLs
    verifyBackupXmlFile(
        xmlFile = File(mainResXmlDir, "data_extraction_rules.xml"),
        requiredSections = listOf("cloud-backup", "device-transfer"),
        requiredDomains = policy.requiredExcludedBackupDomains,
        gateLabel = label,
    )
    verifyBackupXmlFile(
        xmlFile = File(mainResXmlDir, "full_backup_content.xml"),
        requiredSections = listOf("full-backup-content"),
        requiredDomains = policy.requiredExcludedBackupDomains.filterNot { it.startsWith("device_") }.toSet(),
        gateLabel = label,
    )

    // Rule 9b: Merged Release Manifest XML DOM Audit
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
        verifyManifestDom(manifest.readText(Charsets.UTF_8), manifest.path, policy, label)
        logger.lifecycle("[$label] PASS merged manifest DOM audit: ${manifest.path}")
    }

    // Rule 9c: Collect built Release APK / AAB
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

    val isWindows = System.getProperty("os.name").lowercase().contains("win")
    if (releaseApks.isNotEmpty()) {
        val aapt2Name = if (isWindows) "aapt2.exe" else "aapt2"
        val aapt2File = File(sdkDir, "build-tools/$buildToolsVersion/$aapt2Name")
        if (!aapt2File.isFile) {
            throw GradleException("[$label] FAIL: aapt2 binary not found at ${aapt2File.path}")
        }

        val permLineRegex = Regex("""uses-permission(?:-sdk-23)?:\s*name='([^']+)'""")

        for (apk in releaseApks) {
            val permsOut = execTool(listOf(aapt2File.absolutePath, "dump", "permissions", apk.absolutePath), label)
            val declaredPerms = permLineRegex.findAll(permsOut).map { it.groupValues[1] }.toList()
            for (perm in declaredPerms) {
                if (perm !in policy.permissionAllowlist) {
                    throw GradleException(
                        "[$label] FAIL: release APK '${apk.path}' declares disallowed permission '$perm'.",
                    )
                }
            }

            val xmlTreeOut = execTool(
                listOf(aapt2File.absolutePath, "dump", "xmltree", apk.absolutePath, "--file", "AndroidManifest.xml"),
                label,
            )
            val elements = parseAapt2XmlTreeElements(xmlTreeOut)
            val appEls = elements.filter { it.tag == "application" }
            if (appEls.size != 1) {
                throw GradleException(
                    "[$label] FAIL: release APK '${apk.path}' must contain exactly 1 <application> element (found: ${appEls.size}).",
                )
            }
            val appAttrs = appEls.single().attrs
            if (!isXmlTreeFalse(appAttrs["allowBackup"])) {
                throw GradleException(
                    "[$label] FAIL: release APK '${apk.path}' must have allowBackup=false (found: ${appAttrs["allowBackup"]}).",
                )
            }
            if (!isXmlTreeFalse(appAttrs["usesCleartextTraffic"])) {
                throw GradleException(
                    "[$label] FAIL: release APK '${apk.path}' must have usesCleartextTraffic=false (found: ${appAttrs["usesCleartextTraffic"]}).",
                )
            }
            if (isXmlTreeTrue(appAttrs["debuggable"])) {
                throw GradleException(
                    "[$label] FAIL: release APK '${apk.path}' has debuggable=true (found: ${appAttrs["debuggable"]}).",
                )
            }
            if (!appAttrs.containsKey("dataExtractionRules")) {
                throw GradleException("[$label] FAIL: release APK '${apk.path}' missing dataExtractionRules attribute on <application>.")
            }
            if (!appAttrs.containsKey("fullBackupContent")) {
                throw GradleException("[$label] FAIL: release APK '${apk.path}' missing fullBackupContent attribute on <application>.")
            }

            // AND-011: assert required components are exported="false" in final built APK xmltree.
            val componentTags = setOf("provider", "receiver", "service", "activity")
            for (requiredComp in policy.requiredNonExportedComponents) {
                val fqName = if (requiredComp.startsWith(".")) "${policy.applicationId}$requiredComp" else requiredComp
                val match = elements.firstOrNull { el ->
                    el.tag in componentTags &&
                        extractXmlTreeStringValue(el.attrs["name"].orEmpty()).let {
                            it == requiredComp || it == fqName
                        }
                } ?: throw GradleException(
                    "[$label] FAIL: release APK '${apk.path}' missing component '$requiredComp'.",
                )
                if (!isXmlTreeFalse(match.attrs["exported"])) {
                    throw GradleException(
                        "[$label] FAIL: release APK '${apk.path}' component '$requiredComp' must set exported=false (found: ${match.attrs["exported"]}).",
                    )
                }
            }

            // AND-011: assert camera & camera.* <uses-feature> entries set required="false" in final built APK xmltree,
            // and when android.permission.CAMERA is declared, require both camera & camera.flash entries to exist.
            val optionalCameraFeatures = mutableSetOf<String>()
            for (feat in elements.filter { it.tag == "uses-feature" }) {
                val featName = extractXmlTreeStringValue(feat.attrs["name"].orEmpty())
                if (featName == "android.hardware.camera" || featName.startsWith("android.hardware.camera.")) {
                    if (!isXmlTreeFalse(feat.attrs["required"])) {
                        throw GradleException(
                            "[$label] FAIL: release APK '${apk.path}' <uses-feature '$featName'> must set required=false (found: ${feat.attrs["required"]}).",
                        )
                    }
                    optionalCameraFeatures.add(featName)
                }
            }
            if ("android.permission.CAMERA" in declaredPerms) {
                val requiredOptionalFeatures = listOf("android.hardware.camera", "android.hardware.camera.flash")
                val missingFeatures = requiredOptionalFeatures.filterNot { it in optionalCameraFeatures }
                if (missingFeatures.isNotEmpty()) {
                    throw GradleException(
                        "[$label] FAIL: release APK '${apk.path}' declares android.permission.CAMERA but is missing required optional <uses-feature required=false> entries: $missingFeatures.",
                    )
                }
            }

            verifyNoticesInsideArchive(apk, policy, label)
            logger.lifecycle("[$label] PASS aapt2 + archive hygiene + notices audit: ${apk.path}")
        }
    }

    // Rule 9d: AAB audit (fail-closed when bundletool is missing!)
    if (releaseAabs.isNotEmpty()) {
        val btCmd = findBundletoolCommand(explicitBundletoolJar)
            ?: throw GradleException(
                "[$label] FAIL: release AAB(s) produced (${releaseAabs.joinToString { it.name }}) " +
                    "but bundletool is unavailable (fail-closed). Set -Ppiq.bundletool.jar, " +
                    "PIQ_BUNDLETOOL_JAR, or add bundletool to PATH.",
            )
        for (aab in releaseAabs) {
            val manifestXml = execTool(
                btCmd + listOf("dump", "manifest", "--bundle=${aab.absolutePath}"),
                label,
            )
            verifyManifestDom(manifestXml, aab.path, policy, label)
            verifyNoticesInsideArchive(aab, policy, label)
            logger.lifecycle("[$label] PASS bundletool + archive hygiene + notices audit: ${aab.path}")
        }
    }
}

val privacyPolicyFile = rootProject.file("../tool/ci/privacy_gate_policy.json")
val bundletoolJarProp = providers.gradleProperty("piq.bundletool.jar").orNull?.trim()?.takeIf { it.isNotEmpty() }
    ?: System.getenv("PIQ_BUNDLETOOL_JAR")?.trim()?.takeIf { it.isNotEmpty() }

val privacyGateDebug = tasks.register("privacyGateDebug") {
    group = "verification"
    description = "Pre-build Privacy Gate v3 (Rules R1-R8) for Debug sources and assets."
    val mainAssetsDir = project.file("src/main/assets")
    val mainResDir = project.file("src/main/res")
    val intermediateAssetsDir = layout.buildDirectory.dir("intermediates/assets/debug")
    val repoAssetsDir = rootProject.file("../assets")
    val webFrontendDir = rootProject.file("../web_frontend")
    doLast {
        val policy = loadAndroidPrivacyPolicy(privacyPolicyFile)
        runPrivacyGate(
            listOf(
                PrivacyScanTarget(mainAssetsDir),
                PrivacyScanTarget(mainResDir),
                PrivacyScanTarget(intermediateAssetsDir.get().asFile),
                // Source-only assets/fonts/OFL.txt stays in repo for provenance (V4-D07);
                // runtime exclusion is enforced on intermediateAssetsDir + packaged APK/AAB.
                PrivacyScanTarget(repoAssetsDir, enforceRuntimeForbiddenNames = false),
                PrivacyScanTarget(webFrontendDir),
            ),
            policy,
            "privacyGateDebug",
        )
    }
}

val privacyGateRelease = tasks.register("privacyGateRelease") {
    group = "verification"
    description = "Pre-build Privacy Gate v3 (Rules R1-R8) for Release sources and assets."
    val mainAssetsDir = project.file("src/main/assets")
    val mainResDir = project.file("src/main/res")
    val intermediateAssetsDir = layout.buildDirectory.dir("intermediates/assets/release")
    val repoAssetsDir = rootProject.file("../assets")
    val webFrontendDir = rootProject.file("../web_frontend")
    doLast {
        val policy = loadAndroidPrivacyPolicy(privacyPolicyFile)
        runPrivacyGate(
            listOf(
                PrivacyScanTarget(mainAssetsDir),
                PrivacyScanTarget(mainResDir),
                PrivacyScanTarget(intermediateAssetsDir.get().asFile),
                PrivacyScanTarget(repoAssetsDir, enforceRuntimeForbiddenNames = false),
                PrivacyScanTarget(webFrontendDir),
            ),
            policy,
            "privacyGateRelease",
        )
    }
}

val privacyGatePackagedDebug = tasks.register("privacyGatePackagedDebug") {
    group = "verification"
    description = "Post-package Privacy Gate v3 (Rules R1-R8) for Debug assets and APKs."
    mustRunAfter(tasks.matching { it.name == "assembleDebug" })
    val intermediateAssetsDir = layout.buildDirectory.dir("intermediates/assets/debug")
    val apkDebugDir = layout.buildDirectory.dir("outputs/apk/debug")
    val flutterApkDir = layout.buildDirectory.dir("outputs/flutter-apk")
    doLast {
        val policy = loadAndroidPrivacyPolicy(privacyPolicyFile)
        runPrivacyGate(
            listOf(
                PrivacyScanTarget(intermediateAssetsDir.get().asFile),
                PrivacyScanTarget(apkDebugDir.get().asFile),
                PrivacyScanTarget(flutterApkDir.get().asFile) { file ->
                    file.name.contains("debug", ignoreCase = true) && file.name.endsWith(".apk", ignoreCase = true)
                },
            ),
            policy,
            "privacyGatePackagedDebug",
        )
    }
}

val privacyGatePackagedRelease = tasks.register("privacyGatePackagedRelease") {
    group = "verification"
    description = "Post-package Privacy Gate v3 (Rules R1-R9 + R11 notices + APK/AAB audit) for Release."
    mustRunAfter(tasks.matching { it.name in setOf("assembleRelease", "bundleRelease") })
    val intermediateAssetsDir = layout.buildDirectory.dir("intermediates/assets/release")
    val apkReleaseDir = layout.buildDirectory.dir("outputs/apk/release")
    val flutterApkDir = layout.buildDirectory.dir("outputs/flutter-apk")
    val bundleReleaseDir = layout.buildDirectory.dir("outputs/bundle/release")
    val mergedManifestDir = layout.buildDirectory.dir("intermediates/merged_manifests/release")
    val mainResXmlDir = project.file("src/main/res/xml")
    val sdkDirProvider = providers.provider { android.sdkDirectory }
    val buildToolsVerProvider = providers.provider { android.buildToolsVersion }
    doLast {
        val policy = loadAndroidPrivacyPolicy(privacyPolicyFile)
        val flutterReleaseFilter: (File) -> Boolean = { file ->
            file.name.contains("release", ignoreCase = true) && file.name.endsWith(".apk", ignoreCase = true)
        }
        runPrivacyGate(
            listOf(
                PrivacyScanTarget(intermediateAssetsDir.get().asFile),
                PrivacyScanTarget(apkReleaseDir.get().asFile),
                PrivacyScanTarget(flutterApkDir.get().asFile, fileFilter = flutterReleaseFilter),
                PrivacyScanTarget(bundleReleaseDir.get().asFile),
            ),
            policy,
            "privacyGatePackagedRelease",
            isReleaseArtifact = true,
        )
        runReleaseManifestAndArtifactAudit(
            mergedManifestDir = mergedManifestDir.get().asFile,
            mainResXmlDir = mainResXmlDir,
            releaseApkDirs = listOf(
                PrivacyScanTarget(apkReleaseDir.get().asFile),
                PrivacyScanTarget(flutterApkDir.get().asFile, fileFilter = flutterReleaseFilter),
            ),
            releaseBundleDir = bundleReleaseDir.get().asFile,
            sdkDir = sdkDirProvider.get(),
            buildToolsVersion = buildToolsVerProvider.get(),
            explicitBundletoolJar = bundletoolJarProp,
            policy = policy,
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
