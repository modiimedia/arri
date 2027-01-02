plugins {
    id("org.gradle.toolchains.foojay-resolver-convention") version "0.5.0"
}
rootProject.name = "TestClientKotlin"

// the client runtime generated clients depend on
includeBuild("../../../languages/kotlin/kotlin-client")
