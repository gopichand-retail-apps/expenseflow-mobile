import java.security.KeyStore
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.cert.X509Certificate
import java.util.HexFormat

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val itApplicationId = "com.gopichandretailapps.expenseflow.it"
val storeApplicationId = providers.environmentVariable("EXPENSEFLOW_STORE_APPLICATION_ID")
val lastStoreVersion = providers.environmentVariable("EXPENSEFLOW_STORE_LAST_VERSION_CODE")
val uploadKeyPath = providers.environmentVariable("EXPENSEFLOW_STORE_KEYSTORE")
val uploadKeyStorePassword = providers.environmentVariable("EXPENSEFLOW_STORE_KEYSTORE_PASSWORD")
val uploadKeyAlias = providers.environmentVariable("EXPENSEFLOW_STORE_KEY_ALIAS")
val uploadKeyPassword = providers.environmentVariable("EXPENSEFLOW_STORE_KEY_PASSWORD")
val uploadKeyFingerprint = providers.environmentVariable("EXPENSEFLOW_STORE_CERT_SHA256")
val candidateVersion = flutter.versionCode

android {
    namespace = "com.gopichandretailapps.expenseflow"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = itApplicationId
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

    signingConfigs {
        create("storeUpload") {
            storeFile = uploadKeyPath.orNull?.let(::file)
            storePassword = uploadKeyStorePassword.orNull
            keyAlias = uploadKeyAlias.orNull
            keyPassword = uploadKeyPassword.orNull
        }
    }

    flavorDimensions += "distribution"
    productFlavors {
        create("it") {
            dimension = "distribution"
            signingConfig = signingConfigs.getByName("debug")
        }
        create("store") {
            dimension = "distribution"
            // Keeps IT configuration independent. The store task rejects absent configuration.
            applicationId = storeApplicationId.getOrElse("local.expenseflow.unconfigured")
            signingConfig = signingConfigs.getByName("storeUpload")
        }
    }
}

androidComponents {
    beforeVariants(selector().withFlavor("distribution" to "store")) { variant ->
        if (variant.buildType != "release") variant.enable = false
    }
}

val validateStoreRelease by tasks.registering {
    doLast {
        val packageId = storeApplicationId.orNull
        check(packageId != null && packageId != itApplicationId &&
            packageId != "local.expenseflow.unconfigured" &&
            !packageId.endsWith(".it") && !packageId.endsWith(".dev") &&
            packageId.matches(Regex("[a-z][a-z0-9_]*(\\.[a-z][a-z0-9_]*)+"))) {
            "Set EXPENSEFLOW_STORE_APPLICATION_ID to the approved store package or a disposable rehearsal ID."
        }
        val previous = lastStoreVersion.orNull?.toIntOrNull()
        check(previous != null && previous >= 0 && candidateVersion in 1..2_100_000_000 && candidateVersion > previous) {
            "Set EXPENSEFLOW_STORE_LAST_VERSION_CODE (0 for a first build) and pass a higher Flutter --build-number."
        }
        val path = uploadKeyPath.orNull
        val storePassword = uploadKeyStorePassword.orNull
        val alias = uploadKeyAlias.orNull
        val keyPassword = uploadKeyPassword.orNull
        val fingerprint = uploadKeyFingerprint.orNull?.replace(":", "")?.lowercase()
        check(!path.isNullOrBlank() && !storePassword.isNullOrEmpty() && !alias.isNullOrBlank() &&
            !keyPassword.isNullOrEmpty() && fingerprint?.matches(Regex("[a-f0-9]{64}")) == true) {
            "Supply the store upload keystore, passwords, alias and EXPENSEFLOW_STORE_CERT_SHA256."
        }
        val certificate = runCatching {
            val key = KeyStore.getInstance(file(path), storePassword.toCharArray())
            check(key.getKey(alias, keyPassword.toCharArray()) is PrivateKey)
            key.getCertificate(alias) as X509Certificate
        }.getOrNull() ?: error("Cannot unlock the configured ExpenseFlow store signing key.")
        check(!certificate.subjectX500Principal.name.contains("CN=Android Debug", ignoreCase = true)) {
            "The Android Debug certificate cannot sign the ExpenseFlow store variant."
        }
        val actual = MessageDigest.getInstance("SHA-256").digest(certificate.encoded)
        check(HexFormat.of().formatHex(actual) == fingerprint) {
            "The store signing certificate does not match EXPENSEFLOW_STORE_CERT_SHA256."
        }
    }
}

tasks.matching { it.name == "preStoreReleaseBuild" || it.name == "validateSigningStoreRelease" }
    .configureEach { dependsOn(validateStoreRelease) }

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
