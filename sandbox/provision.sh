#!/usr/bin/env bash
# Deliver a host's per-repo deploy keys to a running sandbox and trigger the
# in-VM project provisioning service.
#
# Usage:
#   sandbox/provision.sh <host> <ssh-target>
#
# Example:
#   sandbox/provision.sh epinephrine austin@epinephrine.impetuo.us
#
# The encrypted secret is decrypted locally and each key is streamed over SSH,
# so key material never lands in Proxmox configuration. The template stays
# key-free, and each host receives only its own keys.
#
# Requires: age, jq, ssh. The age identity defaults to the Monaco key JSON at
# secrets/ssh/machine-monaco.json; override it with AGE_IDENTITY. Extra SSH
# options can be passed through SSH_OPTS.
set -euo pipefail

if [ "$#" -ne 2 ]; then
	echo "usage: $0 <host> <ssh-target>" >&2
	exit 2
fi

for bin in age jq ssh; do
	if ! command -v "$bin" >/dev/null 2>&1; then
		echo "missing required command: $bin" >&2
		exit 1
	fi
done

host="$1"
target="$2"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
age_identity="${AGE_IDENTITY:-$repo_root/secrets/ssh/machine-monaco.json}"
secret_file="$repo_root/sandbox/secrets.age"

if [ ! -f "$age_identity" ]; then
	echo "missing age identity: $age_identity (set AGE_IDENTITY)" >&2
	exit 1
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

jq -r .private_key "$age_identity" >"$tmp/identity"
chmod 600 "$tmp/identity"
age -d -i "$tmp/identity" "$secret_file" >"$tmp/secrets.json"

# shellcheck disable=SC2206
ssh_opts=(${SSH_OPTS:-} -o BatchMode=yes)

keys="$(jq -r --arg host "$host" '.[$host] | keys[]' "$tmp/secrets.json")"
if [ -z "$keys" ]; then
	echo "no keys for host '$host' in $secret_file" >&2
	exit 1
fi

for key in $keys; do
	# The manifest refers to generic key names; the secret stores
	# "<host>-<site>-<repo>". Strip the host prefix.
	generic="${key#"$host"-}"
	jq -r --arg host "$host" --arg key "$key" '.[$host][$key].private_key' "$tmp/secrets.json" |
		ssh "${ssh_opts[@]}" "$target" \
			"umask 077; mkdir -p ~/.ssh; cat > ~/.ssh/$generic; chmod 600 ~/.ssh/$generic"
	echo "installed $key -> ~/.ssh/$generic"
done

ssh "${ssh_opts[@]}" "$target" '
	if [ "$(systemctl show -p LoadState --value sandbox-projects.service 2>/dev/null)" = "loaded" ]; then
		sudo systemctl restart sandbox-projects
		systemctl is-active sandbox-projects
	else
		echo "sandbox-projects unit not present; keys installed only" >&2
	fi
' </dev/null
