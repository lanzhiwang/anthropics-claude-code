#!/bin/bash

set -e

# Parse command line arguments
TARGET="$1" # Optional target parameter

# Validate target if provided
if [[ -n "$TARGET" ]] && [[ ! "$TARGET" =~ ^(stable|latest|[0-9]+\.[0-9]+\.[0-9]+(-[^[:space:]]+)?)$ ]]; then
	echo "Usage: $0 [stable|latest|VERSION]" >&2
	exit 1
fi

GCS_BUCKET="https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases"
DOWNLOAD_DIR="$HOME/.claude/downloads"
# DOWNLOAD_DIR=/home/codespace/.claude/downloads

# Check for required dependencies
DOWNLOADER=""
if command -v curl >/dev/null 2>&1; then
	DOWNLOADER="curl"
elif command -v wget >/dev/null 2>&1; then
	DOWNLOADER="wget"
else
	echo "Either curl or wget is required but neither is installed" >&2
	exit 1
fi
# DOWNLOADER=curl

# Check if jq is available (optional)
HAS_JQ=false
if command -v jq >/dev/null 2>&1; then
	HAS_JQ=true
fi
# HAS_JQ=true

# Download function that works with both curl and wget
download_file() {
	local url="$1"
	local output="$2"

	if [ "$DOWNLOADER" = "curl" ]; then
		if [ -n "$output" ]; then
			curl -fsSL -o "$output" "$url"
		else
			curl -fsSL "$url"
		fi
	elif [ "$DOWNLOADER" = "wget" ]; then
		if [ -n "$output" ]; then
			wget -q -O "$output" "$url"
		else
			wget -q -O - "$url"
		fi
	else
		return 1
	fi
}

# Simple JSON parser for extracting checksum when jq is not available
get_checksum_from_manifest() {
	local json="$1"
	local platform="$2"

	# Normalize JSON to single line and extract checksum
	json=$(echo "$json" | tr -d '\n\r\t' | sed 's/ \+/ /g')

	# Extract checksum for platform using bash regex
	if [[ $json =~ \"$platform\"[^}]*\"checksum\"[[:space:]]*:[[:space:]]*\"([a-f0-9]{64})\" ]]; then
		echo "${BASH_REMATCH[1]}"
		return 0
	fi

	return 1
}

# Detect platform
case "$(uname -s)" in
Darwin) os="darwin" ;;
Linux) os="linux" ;;
*)
	echo "Windows is not supported" >&2
	exit 1
	;;
esac
# os=linux

case "$(uname -m)" in
x86_64 | amd64) arch="x64" ;;
arm64 | aarch64) arch="arm64" ;;
*)
	echo "Unsupported architecture: $(uname -m)" >&2
	exit 1
	;;
esac
# arch=x64

# Check for musl on Linux and adjust platform accordingly
if [ "$os" = "linux" ]; then
	if [ -f /lib/libc.musl-x86_64.so.1 ] || [ -f /lib/libc.musl-aarch64.so.1 ] || ldd /bin/ls 2>&1 | grep -q musl; then
		platform="linux-${arch}-musl"
	else
		platform="linux-${arch}"
	fi
else
	platform="${os}-${arch}"
fi
# platform=linux-x64

mkdir -p "$DOWNLOAD_DIR"
# mkdir -p /home/codespace/.claude/downloads

# Always download latest version (which has the most up-to-date installer)
version=$(download_file "$GCS_BUCKET/latest")
# download_file https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/latest
# curl -fsSL https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/latest
# ersion=2.1.31

# Download manifest and extract checksum
manifest_json=$(download_file "$GCS_BUCKET/$version/manifest.json")
# download_file https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/2.1.31/manifest.json
# curl -fsSL https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/2.1.31/manifest.json
# manifest_json='{
#   "version": "2.1.31",
#   "buildDate": "2026-02-04T00:03:32Z",
#   "platforms": {
#     "darwin-arm64": {
#       "binary": "claude",
#       "checksum": "8ae572cf525b2eec2da17a9100355413c4d59a43c124733e5cf1356dc50a576a",
#       "size": 180472304
#     },
#     "darwin-x64": {
#       "binary": "claude",
#       "checksum": "085e56afd75c861b37dc5269bb4c7277baa836cf6c0617c8d405cd570dc189d7",
#       "size": 186769344
#     },
#     "linux-arm64": {
#       "binary": "claude",
#       "checksum": "0999b04ab563343c56ac1b8c335927aeab3ea3402d5bd85e061e6e0cb3226c26",
#       "size": 214875755
#     },
#     "linux-x64": {
#       "binary": "claude",
#       "checksum": "ea0da67ac8554a11bdf1da9659ae2a29b497f3e4a36ba3e776c68b7a65f52fea",
#       "size": 222680760
#     },
#     "linux-arm64-musl": {
#       "binary": "claude",
#       "checksum": "4633f6d242d2c31ef3d76dd129b0854401d1197cb146eeac7eefcbd06e41459f",
#       "size": 210139787
#     },
#     "linux-x64-musl": {
#       "binary": "claude",
#       "checksum": "2b6e735ee2cf55844528cd8fba0f84863eec110bfccabe08066039481c144a72",
#       "size": 215369336
#     },
#     "win32-x64": {
#       "binary": "claude.exe",
#       "checksum": "b1c6cef14f4cb26c6871082174968ef1610b73364bd343c262a06353d3649254",
#       "size": 232565920
#     }
#   }
# }'

# Use jq if available, otherwise fall back to pure bash parsing
if [ "$HAS_JQ" = true ]; then
	checksum=$(echo "$manifest_json" | jq -r ".platforms[\"$platform\"].checksum // empty")
else
	checksum=$(get_checksum_from_manifest "$manifest_json" "$platform")
fi
# checksum=ea0da67ac8554a11bdf1da9659ae2a29b497f3e4a36ba3e776c68b7a65f52fea

# Validate checksum format (SHA256 = 64 hex characters)
if [ -z "$checksum" ] || [[ ! "$checksum" =~ ^[a-f0-9]{64}$ ]]; then
	echo "Platform $platform not found in manifest" >&2
	exit 1
fi

# Download and verify
binary_path="$DOWNLOAD_DIR/claude-$version-$platform"
# binary_path=/home/codespace/.claude/downloads/claude-2.1.31-linux-x64

if ! download_file "$GCS_BUCKET/$version/$platform/claude" "$binary_path"; then
	echo "Download failed" >&2
	rm -f "$binary_path"
	exit 1
fi
# download_file https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/2.1.31/linux-x64/claude /home/codespace/.claude/downloads/claude-2.1.31-linux-x64
# curl -fsSL -o /home/codespace/.claude/downloads/claude-2.1.31-linux-x64 https://storage.googleapis.com/claude-code-dist-86c565f3-f756-42ad-8dfa-d59b1c096819/claude-code-releases/2.1.31/linux-x64/claude

# Pick the right checksum tool
if [ "$os" = "darwin" ]; then
	actual=$(shasum -a 256 "$binary_path" | cut -d' ' -f1)
else
	actual=$(sha256sum "$binary_path" | cut -d' ' -f1)
fi
# actual=ea0da67ac8554a11bdf1da9659ae2a29b497f3e4a36ba3e776c68b7a65f52fea

if [ "$actual" != "$checksum" ]; then
	echo "Checksum verification failed" >&2
	rm -f "$binary_path"
	exit 1
fi

chmod +x "$binary_path"
# chmod +x /home/codespace/.claude/downloads/claude-2.1.31-linux-x64

# Run claude install to set up launcher and shell integration
echo "Setting up Claude Code..."
"$binary_path" install ${TARGET:+"$TARGET"}
# /home/codespace/.claude/downloads/claude-2.1.31-linux-x64 install

# ✔ Claude Code successfully installed!

#   Version: 2.1.31

#   Location: ~/.local/bin/claude

#   Next: Run claude --help to get started

# Clean up downloaded file
rm -f "$binary_path"
# rm -f /home/codespace/.claude/downloads/claude-2.1.31-linux-x64

echo ""
echo "✅ Installation complete!"
echo ""
