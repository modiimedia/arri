plugins {
    kotlin("jvm") version "2.0.20"
    `java-library`
}

val ktorVersion: String by project

group = "com.arrirpc"
version = "0.86.2"

repositories {
    mavenCentral()
}

dependencies {
    api("io.ktor:ktor-client-core:$ktorVersion")
    api("org.jetbrains.kotlinx:kotlinx-serialization-json:1.8.0")
    testImplementation(kotlin("test"))
    testImplementation("io.ktor:ktor-client-cio:$ktorVersion")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.10.1")
}

tasks.test {
    useJUnitPlatform()
    // the message fixtures shared by every implementation
    systemProperty("arri.testFilesDir", rootDir.resolve("../../../tests/test-files").absolutePath)
}

kotlin {
    jvmToolchain(20)
}
