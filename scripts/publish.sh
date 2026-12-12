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
#     [--step all|check|github|sonatype|release [--deployment-id <id>]] [--signing-key-id C932594B] \
#     [--signing-keyring ~/.gnupg/secring.gpg]
#
# Steps: `check` only verifies the preconditions; `github` publishes to GitHub Packages (and Maven Local); `sonatype`
# uploads to a Central Portal staging deployment, closes it, and releases it to Maven Central once the Portal validated
# it without errors or warnings; `release --deployment-id <id>` only releases that already closed deployment of this
# version (the id `sonatype` printed); `all` (the default) runs `github`, then `sonatype`. Maven Central serves the
# release some minutes after the Portal publishes it.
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
deployment_id=""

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
		--deployment-id) deployment_id="${2:?}"; shift 2 ;;
		*) fail "unknown option: $1" ;;
	esac
done

case "$step" in all | check | github | sonatype | release) ;; *) fail "--step must be all, check, github, sonatype or release" ;; esac
# A bare release must name the deployment the earlier `sonatype` step printed, so it can't release another upload.
[[ "$step" != "release" || -n "$deployment_id" ]] || fail "--step release requires --deployment-id"
[[ "$step" == "release" || -z "$deployment_id" ]] || fail "--deployment-id only applies to --step release"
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

# Calls the OSSRH Staging API with basic auth and prints the body, a newline and the HTTP status. The credentials
# reach curl on stdin, never as arguments.
staging_api() {
	local method="$1" url="$2"
	printf 'user = "%s"\n' "$(curl_config_quote "$sonatype_username:$sonatype_password")" |
		curl -sS -K - --connect-timeout 20 --max-time 60 -X "$method" -H 'Accept: application/json' -w '\n%{http_code}' "$url"
}

# Calls the Central Portal Publisher API with the user token as bearer; same output and secrecy as `staging_api`.
portal_api() {
	local method="$1" path="$2"
	printf 'header = "Authorization: Bearer %s"\n' "$portal_token" |
		curl -sS -K - --connect-timeout 20 --max-time 60 -X "$method" -w '\n%{http_code}' \
			"https://central.sonatype.com/api/v1/publisher/$path"
}

# Prints the closed staging repositories of this version as a JSON array.
closed_staging_repositories() {
	local response
	response="$(staging_api GET "${nexus_url%service/local/}manual/search/repositories?ip=any&profile_id=$staging_profile")" ||
		fail "the staging repository search failed"
	[[ "${response##*$'\n'}" == "200" ]] || fail "the staging repository search answered ${response##*$'\n'}"
	printf '%s' "${response%$'\n'*}" | jq -c --arg description "io.fluidsonic.gradle:fluid-gradle:$version" \
		'[.repositories[] | select(.description == $description and .state == "closed")]' ||
		fail "the staging repository search returned no valid JSON"
}

# Polls a Central Portal deployment for up to 15 minutes until its state is one of the given ones. Sets
# `deployment_state` and `deployment_status` (the last status response).
wait_for_deployment_state() {
	local id="$1" response attempt wanted
	shift
	for ((attempt = 0; attempt < 90; attempt++)); do
		response="$(portal_api POST "status?id=$id")" ||
			fail "the status request for deployment $id failed; last state: ${deployment_state:-unknown}"
		[[ "${response##*$'\n'}" == "200" ]] ||
			fail "the status of deployment $id answered ${response##*$'\n'}; last state: ${deployment_state:-unknown}"
		deployment_status="${response%$'\n'*}"
		deployment_state="$(jq -r '.deploymentState // empty' <<<"$deployment_status" 2>/dev/null)" ||
			fail "the status of deployment $id is no valid JSON"
		for wanted in "$@"; do
			[[ "$deployment_state" != "$wanted" ]] || return 0
		done
		sleep 10
	done
	fail "deployment $id is still ${deployment_state:-unknown} after 15 minutes"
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
if [[ "$step" == "all" || "$step" == "sonatype" || "$step" == "release" || "$step" == "check" ]]; then
	command -v jq >/dev/null || fail "jq is required to read the Sonatype and Central Portal responses"
	[[ -n "$sonatype_username" ]] || fail "--sonatype-username is required"
	sonatype_password="$(read_secret "$sonatype_password_file" "Sonatype password")"
	nexus_url="$(sed -n 's/.*sonatypeNexusUrl: String = "\(.*\)"$/\1/p' buildSrc/src/main/kotlin/io/fluidsonic/gradle/buildsupport/PublishingMetadata.kt)"
	[[ -n "$nexus_url" ]] || fail "could not read sonatypeNexusUrl from buildSrc"
	# The same staging-profile lookup the nexus plugin makes.
	profile_response="$(staging_api GET "${nexus_url}staging/profile_evaluate?t=maven2&g=io.fluidsonic.gradle&a=fluid-gradle&v=$version")"
	[[ "${profile_response##*$'\n'}" == "200" ]] ||
		fail "Sonatype endpoint ${nexus_url} answered ${profile_response##*$'\n'} to the credentials"
	staging_profile="$(printf '%s' "${profile_response%$'\n'*}" | jq -r '.data[0].id // empty')"
	[[ -n "$staging_profile" ]] || fail "Sonatype returned no staging profile for io.fluidsonic.gradle"
	portal_token="$(printf '%s:%s' "$sonatype_username" "$sonatype_password" | base64 | tr -d '\n')"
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
	# Remember the closed repositories that already exist, so only the one this upload creates gets released.
	repositories_before="$(closed_staging_repositories)"
	echo "publish: uploading $version to a Central Portal staging deployment"
	(
		unset GITHUB_PACKAGES_AUTH_TOKEN
		SONATYPE_USERNAME="$sonatype_username" SONATYPE_PASSWORD="$sonatype_password" \
			./gradlew "${gradle_options[@]}" publishToSonatype closeSonatypeStagingRepository
	)
	matches="$(jq -c --argjson before "$repositories_before" '[.[] | select(.key as $key | $before | map(.key) | index($key) | not)]' \
		<<<"$(closed_staging_repositories)")"
	[[ "$(jq 'length' <<<"$matches")" == "1" ]] ||
		fail "expected this upload to close one new staging repository for $version, found: $(jq -c '[.[] | {key, portal_deployment_id}]' <<<"$matches")"
	deployment_id="$(jq -r '.[0].portal_deployment_id // empty' <<<"$matches")"
	[[ -n "$deployment_id" ]] || fail "the new staging repository for $version has no Central Portal deployment"
	echo "publish: closed as Central Portal deployment $deployment_id"
fi

if [[ "$step" == "release" ]]; then
	matches="$(jq -c --arg id "$deployment_id" '[.[] | select(.portal_deployment_id == $id)]' <<<"$(closed_staging_repositories)")"
	[[ "$(jq 'length' <<<"$matches")" == "1" ]] || fail "deployment $deployment_id is no closed staging repository of $version"
fi

if [[ "$step" == "all" || "$step" == "sonatype" || "$step" == "release" ]]; then
	# Release only a deployment without staging warnings that the Portal validated without errors. Missing fields count
	# as a failed check.
	staging_warnings="$(jq -c '.[0].warnings' <<<"$matches")"
	[[ "$staging_warnings" == "[]" ]] || fail "deployment $deployment_id has staging warnings: $staging_warnings; not releasing"
	echo "publish: waiting for the Central Portal to validate deployment $deployment_id"
	wait_for_deployment_state "$deployment_id" VALIDATED FAILED PUBLISHING PUBLISHED
	[[ "$deployment_state" == "VALIDATED" ]] || fail "deployment $deployment_id is $deployment_state, not VALIDATED; not releasing"
	errors="$(jq -c '.errors' <<<"$deployment_status")"
	[[ "$errors" == "{}" ]] || fail "deployment $deployment_id is VALIDATED but reports errors: $errors; not releasing"

	echo "publish: releasing deployment $deployment_id to Maven Central"
	release_response="$(portal_api POST "deployment/$deployment_id")" ||
		fail "the release request for deployment $deployment_id failed; check its state at https://central.sonatype.com/publishing/deployments before retrying"
	[[ "${release_response##*$'\n'}" == "204" ]] ||
		fail "releasing deployment $deployment_id answered ${release_response##*$'\n'}: ${release_response%$'\n'*}"
	wait_for_deployment_state "$deployment_id" PUBLISHING PUBLISHED FAILED
	[[ "$deployment_state" != "FAILED" ]] || fail "deployment $deployment_id failed while publishing"
	echo "publish: deployment $deployment_id is $deployment_state; Maven Central serves $version once it syncs, usually within 30 minutes"
fi
