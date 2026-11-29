import com.android.build.gradle.LibraryExtension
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
// does not EQUAL its Java target (Kotlin < Java fails, Kotlin > Java
// fails too — flutter_tts proved the second: Java 11 vs Kotlin 17).
// Plugins ship mixed Java targets (volume_controller / flutter_tts 11,
// audioplayers_android 17) while the Kotlin plugin defaults to 1.8.
// Mirror each plugin module's Java target — read from
// android.compileOptions, which is set during the plugin's own build
// script evaluation, i.e. before any compile task is created — into
// its Kotlin tasks. The :app module is excluded: it uses Java/Kotlin
// 17, set in app/build.gradle.kts.
subprojects {
    if (name != "app") {
        tasks.withType<KotlinCompile>().configureEach {
            val javaVersion = project.extensions
                .findByType(LibraryExtension::class.java)
                ?.compileOptions
                ?.sourceCompatibility
                ?.toString()
            val jvmTarget = when (javaVersion) {
                "17" -> JvmTarget.JVM_17
                "11" -> JvmTarget.JVM_11
                "1.8", "8" -> JvmTarget.JVM_1_8
                else -> null
            }
            if (jvmTarget != null) {
                compilerOptions {
                    this.jvmTarget.set(jvmTarget)
                }
            }
        }
    }
}

// AGP 9 enforces that a library compiles against an SDK at least as
// new as its dependencies require. These modules pin compileSdk 31,
// but androidx.annotation 1.4.0 needs >= 34. Raise ONLY their
// compileSdk to 36 (Flutter 3.50's compileSdk): a blanket bump breaks
// other old Kotlin plugins (installed_apps 1.6.0 no longer compiles
// against SDK 36 — its code assumes the pre-34 non-null
// ApplicationInfo). If another module trips the same check, add its
// name to the list below.
subprojects {
    if (name == "screen_brightness_android" || name == "volume_controller") {
        afterEvaluate {
            extensions.findByType(LibraryExtension::class.java)?.let {
                it.compileSdk = 36
            }
        }
    }
}
