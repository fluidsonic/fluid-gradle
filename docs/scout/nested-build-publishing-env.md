# Nested TestKit builds never inherit the publishing environment variables

Matters when writing a functional test whose nested build must exercise the plugin's publishing setup, or when a test fails only on CI with a duplicate repository or credential error.

CI passes `GITHUB_PACKAGES_AUTH_TOKEN` to the outer `./gradlew check` (`.github/workflows/tests.yml`). The plugin reads that token from the environment or a Gradle property (`PublishingConfigurator` in `sources/PublishingConfigurator.kt`). A nested build that inherited it registered its own credentialed `github` repository beside the test's, so the publish task failed on CI and nowhere else.

`gradleRunner` in `tests/io/fluidsonic/gradle/FunctionalTestSupport.kt` removes `GITHUB_PACKAGES_AUTH_TOKEN`, `SONATYPE_USERNAME`, `SONATYPE_PASSWORD` and their `ORG_GRADLE_PROJECT_` forms from the nested environment (`nestedBuildEnvironment`). That filter also applies to an environment map passed explicitly through `runGradle`'s `environment` parameter, so a token passed that way never reaches the nested build; `githubPublishTask_isConfigurationCacheCompatible` passes one on purpose to pin the filter.

A test that needs the plugin's credentialed `github` repository must write the token into the nested project's `gradle.properties`, as the `RegisteredByPlugin` case does in `GithubPackagesPublishRetryFunctionalTest.kt`.

Related: `github-packages-retry-testing.md`, `publishing.md`.
