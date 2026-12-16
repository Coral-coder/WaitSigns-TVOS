plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "com.lightwave.wait"
    compileSdk = 34

    defaultConfig {
        applicationId = "com.lightwave.wait"
        minSdk = 21
        targetSdk = 34
        // CI passes a higher code on every build so the app's own updater can tell builds apart.
        versionCode = (project.findProperty("ppVersionCode") as String?)?.toInt() ?: 1
        versionName = (project.findProperty("ppVersionName") as String?) ?: "1.0"
    }

    // Android only installs an update signed with the same key as the installed build, so the
    // release key comes from CI secrets (never from the repo).
    signingConfigs {
        create("release") {
            val storePath = System.getenv("PP_KEYSTORE_FILE")
            if (!storePath.isNullOrBlank() && file(storePath).exists()) {
                storeFile = file(storePath)
                storePassword = System.getenv("PP_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("PP_KEY_ALIAS")
                keyPassword = System.getenv("PP_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            if (!System.getenv("PP_KEYSTORE_FILE").isNullOrBlank()) {
                signingConfig = signingConfigs.getByName("release")
            }
            isMinifyEnabled = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    lint {
        // The build workflow runs lint for one thing: a call this app's oldest Android lacks.
        checkOnly += "NewApi"
        abortOnError = true
        checkReleaseBuilds = false
    }
}

dependencies {
    // Video for shows, streams and multiview (HLS and MP4/MOV).
    implementation("androidx.media3:media3-exoplayer:1.3.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.3.1")
    // QR code for phone setup.
    implementation("com.google.zxing:core:3.5.3")

    testImplementation("junit:junit:4.13.2")
    // The real org.json for JVM tests (android.jar only has stubs).
    testImplementation("org.json:json:20231013")
}

tasks.withType<Test>().configureEach {
    testLogging {
        showStandardStreams = true
        events(org.gradle.api.tasks.testing.logging.TestLogEvent.FAILED)
        exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL
    }
}
