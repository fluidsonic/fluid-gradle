#!/usr/bin/env bash
# Publishes fluid-gradle's current version to GitHub Packages and to Maven Central (through the Central Portal's
# OSSRH Staging API), after checking the release preconditions.
#
# Secrets are read from files and handed to Gradle through its environment only: they never appear in arguments,
# shell history or output.
#
# Usage:
#   scripts/publish.sh --version 4.3.0 \
#     --github-token-file <file> \
#     --sonatype-username <user token name> --sonatype-password-file <file> \
#     [--step all|check|github|sonatype] [--signing-key-id C932594B] [--signing-keyring ~/.gnupg/secring.gpg]
#
# Steps: `check` only verifies the preconditions; `github` publishes to GitHub Packages (and Maven Local); `sonatype`
# uploads to a Central Portal staging deployment and closes it; `all` (the default) runs both publish steps in order.
# A closed deployment still needs "Publish" at https://central.sonatype.com/publishing/deployments to reach Maven Central.
set -euo pipefail
set +x

repository="fluidsonic/fluid-gradle"
artifact_path="io/fluidsonic/gradle/fluid-gradle"
signing_key_id="C932594B"
signing_keyring="$HOME/.gnupg/secring.gpg"
step="all"
version=""
github_token_file=""
sonatype_username=""
sonatype_password_file=""

fail() {
	echo "publish: $*" >&2
	exit 1
}

while [[ $# -gt 0 ]]; do
	case "$1" in
		--version) version="${2:?}"; shift 2 ;;
		--step) step="${2:?}"; shift 2 ;;
		--github-token-file) github_token_file="${2:?}"; shift 2 ;;
		--sonatype-username) sonatype_username="${2:?}"; shift 2 ;;
		--sonatype-password-file) sonatype_password_file="${2:?}"; shift 2 ;;
		--signing-key-id) signing_key_id="${2:?}"; shift 2 ;;
		--signing-keyring) signing_keyring="${2:?}"; shift 2 ;;
		*) fail "unknown option: $1" ;;
	esac
done

case "$step" in all | check | github | sonatype) ;; *) fail "--step must be all, check, github or sonatype" ;; esac
[[ -n "$version" ]] || fail "--version is required, e.g. --version 4.3.0"

cd "$(dirname "$0")/.."

# Reads a secret file, failing if it is missing, empty, or readable by anyone but its owner (mode 600 or stricter).
read_secret() {
	local file="$1" name="$2" mode secret
	[[ -n "$file" ]] || fail "$name file is required"
	[[ -f "$file" ]] || fail "$name file not found: $file"
	mode="$(stat -L -f '%Lp' "$file" 2>/dev/null || stat -L -c '%a' "$file")"
	[[ "$mode" =~ ^[0-7]?[0-7]00$ ]] || fail "$name file has mode $mode; run: chmod 600 '$file'"
	secret="$(tr -d '\r\n' <"$file")"
	[[ -n "$secret" ]] || fail "$name file is empty: $file"
	printf '%s' "$secret"
}

# Escapes a value for a double-quoted curl config string.
curl_config_quote() {
	local value="${1//\\/\\\\}"
	printf '%s' "${value//\"/\\\"}"
}

echo "publish: checking preconditions for $version"

# 1. The checkout is main's published tip, with no uncommitted changes and no untracked files that would go into the
#    build (IDE settings under .idea/ are ignored).
git fetch --quiet origin main
head="$(git rev-parse HEAD)"
[[ "$head" == "$(git rev-parse origin/main)" ]] || fail "HEAD $head is not origin/main; publish only main's published tip"
changes="$(git status --porcelain --untracked-files=no -- . ':!.idea')"
[[ -z "$changes" ]] || fail "the checkout has uncommitted changes"
untracked="$(git status --porcelain -- sources buildSrc gradle build.gradle.kts settings.gradle.kts gradle.properties)"
[[ -z "$untracked" ]] || fail "the checkout has untracked build inputs"

# 2. The build's version is the one being released, it is no snapshot, and Maven Central does not have it yet.
build_version="$(sed -n 's/^version = "\(.*\)"$/\1/p' build.gradle.kts)"
[[ "$build_version" == "$version" ]] || fail "build.gradle.kts has version '$build_version', not '$version'"
[[ "$version" != *SNAPSHOT* ]] || fail "refusing to publish a snapshot version"
grep -qF "## [$version]" CHANGELOG.md || fail "CHANGELOG.md has no '## [$version]' section"
central_status="$(curl -sS -o /dev/null -w '%{http_code}' "https://repo1.maven.org/maven2/$artifact_path/$version/fluid-gradle-$version.pom")"
[[ "$central_status" == "404" ]] || fail "Maven Central already answers $central_status for $version"

# 3. CI passed on this commit.
command -v gh >/dev/null || fail "gh is required to check CI; install it and run: gh auth login"
ci="$(gh api "repos/$repository/commits/$head/check-runs?per_page=100" --jq '[.check_runs[] | .conclusion] | unique | join(",")')"
[[ "$ci" == "success" ]] || fail "CI on $head is '${ci:-pending}', not success"

# 4. The signing keyring exists.
[[ -f "$signing_keyring" ]] || fail "signing keyring not found: $signing_keyring"

# 5. Each publish step's credentials are present, and the Sonatype endpoint the build targets accepts them.
if [[ "$step" == "all" || "$step" == "github" || "$step" == "check" ]]; then
	github_token="$(read_secret "$github_token_file" "GitHub Packages token")"
fi
if [[ "$step" == "all" || "$step" == "sonatype" || "$step" == "check" ]]; then
	[[ -n "$sonatype_username" ]] || fail "--sonatype-username is required"
	sonatype_password="$(read_secret "$sonatype_password_file" "Sonatype password")"
	nexus_url="$(sed -n 's/.*sonatypeNexusUrl: String = "\(.*\)"$/\1/p' buildSrc/src/main/kotlin/io/fluidsonic/gradle/buildsupport/PublishingMetadata.kt)"
	[[ -n "$nexus_url" ]] || fail "could not read sonatypeNexusUrl from buildSrc"
	# The same staging-profile lookup the nexus plugin makes. The credentials go to curl on stdin, never as arguments.
	sonatype_status="$(printf 'user = "%s"\n' "$(curl_config_quote "$sonatype_username:$sonatype_password")" |
		curl -sS -K - -H 'Accept: application/json' -o /dev/null -w '%{http_code}' "${nexus_url}staging/profile_evaluate?t=maven2&g=io.fluidsonic.gradle&a=fluid-gradle&v=$version")"
	[[ "$sonatype_status" == "200" ]] || fail "Sonatype endpoint ${nexus_url} answered $sonatype_status to the credentials"
fi

echo "publish: preconditions passed for $version at $head"
[[ "$step" != "check" ]] || exit 0

# No configuration cache: the entry would fingerprint the credentials, and a publish should configure from scratch.
# No daemon: a long-lived daemon would keep the credentials in its environment after the run.
gradle_options=(
	--no-configuration-cache
	--no-daemon
	-Dorg.gradle.internal.http.socketTimeout=120000
	-Dorg.gradle.internal.http.connectionTimeout=120000
	-Psigning.keyId="$signing_key_id"
	-Psigning.password=
	-Psigning.secretKeyRingFile="$signing_keyring"
)

if [[ "$step" == "all" || "$step" == "github" ]]; then
	echo "publish: publishing $version to GitHub Packages"
	# `publish` targets every configured repository, so keep the Sonatype one unconfigured here. The subshells and
	# assignment prefixes keep each secret out of any process's arguments.
	(
		unset SONATYPE_USERNAME SONATYPE_PASSWORD
		GITHUB_PACKAGES_AUTH_TOKEN="$github_token" ./gradlew "${gradle_options[@]}" publishToMavenLocal publish
	)
fi

if [[ "$step" == "all" || "$step" == "sonatype" ]]; then
	echo "publish: uploading $version to a Central Portal staging deployment"
	(
		unset GITHUB_PACKAGES_AUTH_TOKEN
		SONATYPE_USERNAME="$sonatype_username" SONATYPE_PASSWORD="$sonatype_password" \
			./gradlew "${gradle_options[@]}" publishToSonatype closeSonatypeStagingRepository
	)
	echo "publish: closed; press Publish at https://central.sonatype.com/publishing/deployments to release $version to Maven Central"
fi
