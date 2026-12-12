# Changelog

## [4.3.0] - 2026-12-12

### Changed
- Kotlin updated to 2.5.0 (KSP to 2.3.15)
- Gradle wrapper updated to 9.9.4; consuming libraries default to the same wrapper version
- Dokka updated to 2.3.1, Gradle Versions plugin to 0.67.0, ktlint-gradle to 15.0.1, detekt to 2.0.0-alpha.8
- GitHub Actions updated (`gradle/actions` v6.5.0, `actions/setup-java` v6.3.0)
- Releases are published with `scripts/publish.sh`, which checks the preconditions first and reads the credentials from files

## [4.2.0] - 2026-09-18

### Changed
- Failed SNAPSHOT publications to GitHub Packages are republished with a fresh build number, up to three attempts; release publications and other repositories are unchanged
- Gradle wrapper updated to 9.7.1; consuming libraries default to the same wrapper version
- JUnit updated to 6.1.3, including the version injected into consumers' JVM test source sets
- KSP updated to 2.3.12
- Gradle Versions plugin updated to 0.64.0 on its new `io.github.ben-manes` coordinates
- `./gradlew dependencyUpdates` no longer needs `--no-configuration-cache --no-parallel`
- Gradle Plugin Publish updated to 2.2.1, detekt to 2.0.0-alpha.6, ktlint to 1.8.0
- GitHub Actions updated (`gradle/actions` v6.3.0, `actions/setup-java` v6.0.1)
- Functional tests run concurrently and keep TestKit's dependency cache outside `build/`, so `clean` builds no longer re-download it

### Security
- Kotlin updated to 2.4.20, fixing CVE-2026-53914 (GHSA-r937-wjx7-w2jp) in the Kotlin Gradle plugin applied to every consuming build

## [4.1.0] - 2026-07-27

### Changed
- The Gradle wrapper task now downloads and pins the distribution's SHA-256 checksum automatically when you run `./gradlew wrapper`, so bumping the Gradle version no longer requires passing `--gradle-distribution-sha256-sum` by hand; the fetched checksum is printed for you to cross-check against https://gradle.org/release-checksums/ before committing
- Test tasks are now quiet by default: instead of an event per passed, skipped, and standard-stream line, a successful run prints one summary line per test task (`:module:jvmTest — 50 tests, all passed`) and a failure prints that summary with its counts plus the full exception, causes, and stack trace. On a 50-test module a successful run drops from 270 to 21 lines of output, so a failure is no longer buried in noise. Per-test standard output and standard error are unchanged in the HTML report at `<module>/build/reports/tests/<task>/index.html`, and `./gradlew check --info` restores the previous verbose console output. Anything that parses `PASSED` lines out of build logs must switch to `--info`, the JUnit XML, or the HTML report

## [4.0.0] - 2026-07-24

### Added
- Dependabot configuration for automated dependency updates (Gradle and GitHub Actions ecosystems, weekly)
- Scout knowledge base under `docs/scout/` documenting non-obvious, repo-specific conventions and traps
- Per-module JVM target selection via `jvm { jdk(version) }` in the target DSL (JDK 21–24; defaults to 21)
- Kotlin linting and static analysis via ktlint and detekt, enforced by `./gradlew check` and in CI
- Automatic Dokka cross-module aggregation for multi-module libraries — cross-module KDoc links resolve without a manual `dokka(project(...))` block in the root build script

### Changed
- Kotlin updated to 2.4.10 (KSP to 2.3.10); language and API baseline raised to 2.4
- Gradle wrapper updated to 9.6.1
- Dokka updated to 2.2.0
- JUnit updated to 6.1.2
- Gradle Plugin Publish updated to 2.1.1
- Gradle Versions plugin updated to 0.54.0
- GitHub Actions pinned to full commit SHAs (`actions/checkout` v7.0.1, `actions/setup-java` v5.6.0)
- JUnit test dependencies consolidated onto the Gradle version catalog
- Renamed the opt-out DSL methods to `disableDokka()`, `disablePublishing()`, `disableExplicitApi()`, and `disableKotlinDependencyVersionAlignment()` for naming consistency
- CI now runs on pull requests, caches Gradle, and tests against JDK 21 and 25; the Gradle wrapper distribution is pinned by SHA-256 and validated in CI

### Deprecated
- `noDokka()`, `withoutPublishing()`, `withoutExplicitApi()`, and `withoutEnforcingSameVersionForAllKotlinDependencies()` — use the corresponding `disable…` methods (aliases retained for one release)

### Fixed
- Accessing `project.kotlin` before the Kotlin multiplatform plugin is applied now fails with a clear message instead of a bare `NullPointerException`
- Unsupported dependency notations now fail fast with a clear error instead of being silently passed through

### Removed
- `withLanguageFeature(...)` from the language DSL — the underlying Kotlin compiler API was deprecated to error level and removed in Kotlin 2.4 with no replacement

## [3.0.0]

### Added
- KSP annotation processor support via `ksp()` DSL methods in `JvmDependenciesDsl`
- JDK 23 and 24 support in `JdkVersion` enum
- Gradle version catalog (`gradle/libs.versions.toml`) for centralized dependency management
- KDoc documentation on all public API surfaces
- Comprehensive unit test suite (57 tests)
- `CLAUDE.md` project documentation

### Changed
- Minimum JDK target raised from 8 to 21
- Kotlin updated to 2.3.20
- Gradle wrapper updated to 9.4.1
- Dokka updated to 2.1.0 (migrated from v1 to v2 API)
- Gradle Plugin Publish updated to 2.1.0
- JUnit updated to 6.0.3 (unified versioning)
- Common test dependencies simplified to `kotlin("test")`
- Dokka plugin applied by ID instead of class reference

### Deprecated
- `kapt()` methods in `JvmDependenciesDsl` — use `ksp()` instead
- `JsTargetDsl` and `JsDependenciesDsl` — JS target support will be removed in a future version

### Removed
- Darwin/Native target support (iOS, macOS, tvOS, watchOS)
- `KotlinJsCompilerType` parameter from `TargetsDsl.js()` — IR is now the only compiler
- JDK 8-20 from `JdkVersion` enum
- JetBrains Space Maven repository URLs (Space was sunset)
- `junit-platform-runner` dependency (removed in JUnit 6)
- Stale `kotlin.ExperimentalUnsignedTypes` and `kotlin.RequiresOptIn` default opt-ins
- Manual MPP hierarchy template suppression and commented-out Commonizer workarounds
