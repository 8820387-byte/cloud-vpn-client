
allprojects {
    // The QuickJS 0.3.5 native binaries use 4 KB pages. Use the ABI-compatible
    // Android runtime rebuilt with large-page alignment on ARM64.
    configurations.configureEach {
        resolutionStrategy.force(
            "com.github.fast-development.android-js-runtimes:fastdev-jsruntimes-quickjs:0.3.6"
        )
    }
    repositories {
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        maven { url = uri("https://maven.aliyun.com/repository/central") }
        maven { url = uri("https://maven.aliyun.com/repository/public") }
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
