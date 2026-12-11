package io.fluidsonic.gradle

import org.gradle.testkit.runner.BuildResult
import org.gradle.testkit.runner.GradleRunner
import java.io.File

/** A fresh, empty project directory for a TestKit build, deleted with its contents when the test JVM exits. */
internal fun createFunctionalTestDirectory(): File {
	val directory = File.createTempFile("fluid-gradle-functional", "")
	directory.delete()
	directory.mkdirs()
	Runtime.getRuntime().addShutdownHook(Thread { directory.deleteRecursively() })

	return directory
}

internal fun runGradle(
	projectDirectory: File,
	vararg arguments: String,
	environment: Map<String, String> = System.getenv(),
): BuildResult = gradleRunner(projectDirectory, *arguments, environment = environment).build()

internal fun runGradleAndFail(projectDirectory: File, vararg arguments: String): BuildResult = gradleRunner(projectDirectory, *arguments).buildAndFail()

/**
 * A TestKit runner whose nested build sees [environment] minus the publishing credentials the plugin reads. CI passes
 * `GITHUB_PACKAGES_AUTH_TOKEN` to the outer build, and a nested build inheriting it gets the plugin's credentialed
 * `github` repository on top of whatever the test sets up.
 */
internal fun gradleRunner(
	projectDirectory: File,
	vararg arguments: String,
	environment: Map<String, String> = System.getenv(),
): GradleRunner = GradleRunner.create()
	.withProjectDir(projectDirectory)
	.withPluginClasspath()
	.withArguments(*arguments)
	// TestKit's in-process debug mode (`-Dorg.gradle.testkit.debug=true`) rejects a custom environment.
	.let { runner -> if (runner.isDebug) runner else runner.withEnvironment(nestedBuildEnvironment(environment)) }
	.let { runner -> testKitDirectory?.let(runner::withTestKitDir) ?: runner }

private fun nestedBuildEnvironment(environment: Map<String, String>): Map<String, String> =
	environment.filterKeys { name ->
		name !in PUBLISHING_ENVIRONMENT_VARIABLES && PUBLISHING_ENVIRONMENT_VARIABLES.none { name == "ORG_GRADLE_PROJECT_$it" }
	}

/** The environment variables the plugin reads to configure publishing (`PublishingConfigurator`, `LibraryConfigurator`). */
private val PUBLISHING_ENVIRONMENT_VARIABLES = setOf("GITHUB_PACKAGES_AUTH_TOKEN", "SONATYPE_PASSWORD", "SONATYPE_USERNAME")

/**
 * The Gradle user home of the nested builds, set by the `test` task (see `build.gradle.kts`). TestKit's default lives
 * under the test JVM's temp dir inside `build/`, where `clean` discards the nested builds' dependency cache.
 */
private val testKitDirectory: File? = System.getProperty("io.fluidsonic.gradle.testKitDirectory")?.let(::File)

internal fun String.occurrenceCount(needle: String): Int = split(needle).size - 1
