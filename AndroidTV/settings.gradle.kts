pluginManagement {
    repositories {
        google()
        // Google's copy of Maven Central first: Maven Central itself sometimes turns GitHub's machines away for asking too often.
        maven("https://maven-central.storage.googleapis.com/maven2")
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        // Google's copy of Maven Central first: Maven Central itself sometimes turns GitHub's machines away for asking too often.
        maven("https://maven-central.storage.googleapis.com/maven2")
        mavenCentral()
    }
}

rootProject.name = "ParkPulseTV"
include(":app")
