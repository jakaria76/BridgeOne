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
// onnxruntime (SFace face match) still compiles against android-33, but the AndroidX libraries
// the app brings in need 34+: compile it against the same SDK as the app.
subprojects {
    afterEvaluate {
        if (project.name == "onnxruntime") {
            project.extensions.configure<com.android.build.gradle.LibraryExtension>("android") { compileSdk = 36 }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

// tflite_flutter compiles its Java for 11 but leaves Kotlin on the JDK's own target, which
// Gradle refuses as inconsistent: its Kotlin follows its Java.
subprojects {
    tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
        if (project.name == "tflite_flutter") compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
