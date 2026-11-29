import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.tasks.KotlinCompile

// Root build script: AGP 9 fails the build when a module's Kotlin JVM
// target (plugins default to 1.8) does not match its Java target (11).
// Align every plugin module's Kotlin target with its Java target (11).
// The :app module is excluded: it uses Java/Kotlin 17, set in
// app/build.gradle.kts.
subprojects {
    if (name != "app") {
        tasks.withType<KotlinCompile>().configureEach {
            compilerOptions {
                jvmTarget.set(JvmTarget.JVM_11)
            }
        }
    }
}
