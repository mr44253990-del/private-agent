import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.tasks.KotlinCompile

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
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}

// AGP 9 / Kotlin 2.x fail the build when a module's Kotlin JVM target
// is LOWER than its Java target (plugins ship mixed Java targets —
// volume_controller 11, audioplayers_android 17 — while the Kotlin
// plugin defaults to 1.8). Set every plugin module's Kotlin target to
// 17, which is >= every plugin's Java target. The :app module is
// excluded: it uses Java/Kotlin 17, set in app/build.gradle.kts.
subprojects {
    if (name != "app") {
        tasks.withType<KotlinCompile>().configureEach {
            compilerOptions {
                jvmTarget.set(JvmTarget.JVM_17)
            }
        }
    }
}
