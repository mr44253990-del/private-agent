import org.gradle.api.tasks.compile.JavaCompile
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
// does not match its Java target. Plugins ship mixed targets (e.g.
// volume_controller is Java 11, audioplayers_android is Java 17) while
// the Kotlin plugin defaults to 1.8. Mirror each plugin module's
// effective Java target into its Kotlin tasks. The :app module is
// excluded: it uses Java/Kotlin 17, set in app/build.gradle.kts.
subprojects {
    if (name != "app") {
        afterEvaluate {
            val javaCompile = tasks.withType<JavaCompile>().firstOrNull()
            val javaTarget = javaCompile?.options?.release?.orNull?.toString()
                ?: javaCompile?.targetCompatibility
                ?: return@afterEvaluate
            val jvmTarget = when (javaTarget) {
                "17" -> JvmTarget.JVM_17
                "11" -> JvmTarget.JVM_11
                "1.8", "8" -> JvmTarget.JVM_1_8
                else -> return@afterEvaluate
            }
            tasks.withType<KotlinCompile>().configureEach {
                compilerOptions {
                    this.jvmTarget.set(jvmTarget)
                }
            }
        }
    }
}
