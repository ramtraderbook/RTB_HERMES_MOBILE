allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
    if (path != ":app") {
        plugins.withId("com.android.library") {
            extensions.configure<com.android.build.gradle.LibraryExtension> {
                lint {
                    checkReleaseBuilds = false
                    abortOnError = false
                }
            }
            // App lint still depends on library analysis tasks in AGP 9.3.
            tasks.configureEach {
                if (name.startsWith("lintVitalAnalyze")) enabled = false
            }
        }
    }
}

// Algunos plugins (p.ej. whisper_ggml) declaran un compileSdk antiguo que choca
// con dependencias que exigen 35+ (ffmpeg_kit). Tras evaluar todos los módulos,
// forzamos compileSdk 37 en los módulos Android de los plugins.
gradle.projectsEvaluated {
    subprojects {
        extensions.findByName("android")?.let { ext ->
            try {
                val android = ext as com.android.build.gradle.BaseExtension
                android.compileSdkVersion("android-37.0")
                // Plugins antiguos (p.ej. vosk_flutter_2) no declaran `namespace`,
                // obligatorio en AGP 8. Si falta, lo tomamos del `group` del módulo
                // (que coincide con el package de su AndroidManifest).
                if (android.namespace == null) {
                    android.namespace = project.group.toString()
                }
            } catch (_: Exception) {
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
