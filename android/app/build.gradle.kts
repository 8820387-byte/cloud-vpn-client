import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

val localPropertiesFile = rootProject.file("local.properties")
val localProperties = Properties().apply {
    if (localPropertiesFile.exists()) {
        localPropertiesFile.inputStream().use { load(it) }
    }
}

val mStoreFile: File = file("keystore.jks")
val mStorePassword: String? = localProperties.getProperty("storePassword")
val mKeyAlias: String? = localProperties.getProperty("keyAlias")
val mKeyPassword: String? = localProperties.getProperty("keyPassword")
val isRelease = mStoreFile.exists()
        && mStorePassword != null
        && mKeyAlias != null
        && mKeyPassword != null

android {
    namespace = "com.follow.clash"
    compileSdk = 35
    ndkVersion = "28.0.13004108"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "me.ihezu.cloud"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (isRelease) {
            create("release") {
                storeFile = mStoreFile
                storePassword = mStorePassword
                keyAlias = mKeyAlias
                keyPassword = mKeyPassword
            }
        }
    }

    buildTypes {
        debug {
            isMinifyEnabled = false
            applicationIdSuffix = ".debug"
        }

        release {
            isMinifyEnabled = true
            isDebuggable = false

            val requireReleaseSigning =
                project.findProperty("requireReleaseSigning")?.toString() == "true" ||
                    System.getenv("CLOUD_REQUIRE_RELEASE_SIGNING") == "true"
            if (requireReleaseSigning && !isRelease) {
                throw GradleException(
                    "正式发布构建缺少 Android 签名材料（keystore.jks 与密码），已拒绝回退 debug 签名"
                )
            }

            signingConfig = if (isRelease) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }

            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation(project(":core"))
    implementation("androidx.core:core-splashscreen:1.0.1")
    implementation("com.google.code.gson:gson:2.10.1")
    implementation("com.android.tools.smali:smali-dexlib2:3.0.9") {
        exclude(group = "com.google.guava", module = "guava")
    }
}

// Direct Gradle packaging can omit the Flutter-generated Java source. Without
// this class the engine starts, but the first device-info RPC never completes.
val verifyReleasePlugins = tasks.register("verifyReleasePlugins") {
    val source = file("src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java")
    doLast {
        check(source.isFile) {
            "Missing GeneratedPluginRegistrant.java. Run flutter pub get before packaging."
        }
        val registration = source.readText()
        for (plugin in listOf("DeviceInfoPlusPlugin", "PackageInfoPlugin",
                "PathProviderPlugin", "SharedPreferencesPlugin", "ConnectivityPlugin")) {
            check(registration.contains(".$plugin(")) {
                "Missing Android plugin $plugin. Regenerate Flutter plugin registration."
            }
        }
    }
}
tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(verifyReleasePlugins)
}
