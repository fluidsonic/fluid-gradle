# fluid-gradle

## Commands

- Build: `./gradlew build`
- Test: `./gradlew test`
- Gate: `./gradlew check` (runs `test`, `ktlintCheck`, and `detekt`)
- Verifying gate: `./gradlew clean build --no-build-cache --rerun-tasks` — the build cache and up-to-date checks make a plain `build` a no-op that verifies nothing
- Dependency check: `./gradlew dependencyUpdates`
- Publish a release: `scripts/publish.sh --version <x.y.z> --github-token-file <file> --sonatype-username <name> --sonatype-password-file <file>` — checks preconditions, publishes to GitHub Packages, then uploads, validates and releases to Maven Central (`--step check|github|sonatype` runs one part; `--step release --deployment-id <id>` releases a closed deployment; header documents the rest)

## Source layout

- Sources: `sources/`
- Tests: `tests/`

## Architecture

Gradle plugin using a DSL -> Builder -> Configuration -> Configurator pattern.

- Package: `io.fluidsonic.gradle`
- Key entry points: `fluidLibrary()` (root project) and `fluidLibraryModule()` (subprojects)
- DSL interfaces define the API surface
- Builder classes collect configuration
- Configuration data classes hold the resolved settings
- Configurator classes apply the configuration to Gradle projects

## Conventions

- Tab indentation (literal tab characters)
- Explicit API mode is enabled
- Kotlin with multiplatform support
- Version tags have no `v` prefix (e.g. `3.0.0`, not `v3.0.0`)
