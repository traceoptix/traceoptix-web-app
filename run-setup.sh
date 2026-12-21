#!/bin/sh
# TraceOptix — install or start a self-hosted installation in one go (PRD 20 DST-25).
#
#   sh run-setup.sh [--dir DIR] [--port PORT] [--url https://traceoptix.example.com] [--version V]
#   sh run-setup.sh --mcp      print the AI-assistant (MCP) settings again; changes nothing
#
# Every step is a README command; this only runs them in order, with the checks first. Safe to
# re-run: an existing compose.yaml and .env are kept, and secrets persist in the setup volume.
# It never uses sudo and prints no secret except the one-time first-login password.
set -eu

# Written by the release export, like compose.yaml's image pins. A copy outside a release keeps
# the placeholder and then only works with a compose.yaml already in the folder.
VERSION="${TRACEOPTIX_VERSION:-0.1.0-rc.2}"
RELEASES="https://github.com/traceoptix/traceoptix-web-app/releases/download"
# The MCP package version this release was tested with (PRD 10 MCP-18), also written by the
# export. Unreplaced, the settings name the package without a version.
MCP_VERSION="${TRACEOPTIX_MCP_VERSION:-0.2.0}"
NEED_ENGINE="26.0.0"
NEED_COMPOSE="2.30.0"

DIR="."
PORT=""
URL=""
MCP_ONLY=""

say() { printf '%s\n' "$*"; }
step() { printf '\n==> %s\n' "$*"; }
fail() {
  printf '\nrun-setup: %s\n' "$*" >&2
  exit 1
}

usage() {
  cat <<'USAGE'
Usage: sh run-setup.sh [options]

  --dir DIR      folder for compose.yaml and .env (default: the current folder)
  --port PORT    port to serve on (default 3000); saved to .env as TRACEOPTIX_PORT
  --url URL      public address, e.g. https://traceoptix.example.com; saved as TRACEOPTIX_URL
  --version V    release to download when the folder has no compose.yaml
  --mcp          only print the settings for connecting AI assistants (MCP); changes nothing
  -h, --help     this text

Re-running is safe: it keeps compose.yaml, .env and all data, and starts what is stopped.
USAGE
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dir) [ $# -ge 2 ] || fail "--dir needs a value"; DIR=$2; shift 2 ;;
    --port) [ $# -ge 2 ] || fail "--port needs a value"; PORT=$2; shift 2 ;;
    --url) [ $# -ge 2 ] || fail "--url needs a value"; URL=$2; shift 2 ;;
    --version) [ $# -ge 2 ] || fail "--version needs a value"; VERSION=$2; shift 2 ;;
    --mcp) MCP_ONLY=1; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; fail "unknown option: $1" ;;
  esac
done

case "$PORT" in
  "") ;;
  *[!0-9]*) fail "--port must be a number, not $PORT" ;;
  *) [ "$PORT" -ge 1 ] && [ "$PORT" -le 65535 ] || fail "--port must be 1-65535" ;;
esac
case "$URL" in
  "" | http://?* | https://?*) ;;
  *) fail "--url must start with http:// or https://, e.g. https://traceoptix.example.com" ;;
esac
case "$URL" in
  */) URL=${URL%/} ;;
esac

# --- helpers -----------------------------------------------------------------------------------

# version_ge HAVE NEED: true when HAVE >= NEED, comparing up to three numeric parts. Strips a
# leading "v" and any "-suffix" / "+suffix" (Compose reports v2.40.3, Engine 26.1.4-ce).
version_ge() {
  awk -v have="$1" -v need="$2" 'BEGIN {
    sub(/^v/, "", have); sub(/[-+].*/, "", have); sub(/[-+].*/, "", need)
    n = split(have, h, "."); split(need, w, ".")
    for (i = 1; i <= 3; i++) {
      a = (i <= n) ? h[i] + 0 : 0; b = w[i] + 0
      if (a > b) exit 0
      if (a < b) exit 1
    }
    exit 0
  }'
}

have() { command -v "$1" >/dev/null 2>&1; }

download() { # URL FILE
  if have curl; then
    curl -fsSL -o "$2" "$1"
  elif have wget; then
    wget -q -O "$2" "$1"
  else
    fail "neither curl nor wget is installed: download $1 by hand into $(pwd)"
  fi
}

sha256_of() {
  if have sha256sum; then
    sha256sum "$1" | awk '{print $1}'
  elif have shasum; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    echo ""
  fi
}

# set_env KEY VALUE: replaces KEY's line in .env, keeps every other line, and keeps .env private.
set_env() {
  umask 077
  [ -f .env ] || : >.env
  tmp=".env.run-setup.$$"
  grep -v "^$1=" .env >"$tmp" || true
  printf '%s=%s\n' "$1" "$2" >>"$tmp"
  mv "$tmp" .env
  chmod 600 .env
}

compose() { docker compose "$@"; }

# read_env KEY: KEY's value in .env, last one wins as in Compose; empty when unset.
read_env() {
  [ -f .env ] || return 0
  sed -n "s/^$1=//p" .env | tail -n 1 | sed -e 's/^"\(.*\)"$/\1/' -e "s/^'\(.*\)'$/\1/"
}

# --- AI assistants (PRD 10 MCP-18) -------------------------------------------------------------
# The tools run in the web app (/api/v1/assistant/<tool>). @traceoptix/mcp is only the local
# connector the AI client launches over stdio, so it runs where the AI client runs: on each
# user's own machine, and on this server when its operator is also a user. So there are two settings: localhost for this machine, and
# the public HTTPS address for everyone else. No token is ever created, read or printed here.

TOKEN_PLACEHOLDER="PASTE_YOUR_OWN_TOKEN_HERE"

mcp_package() {
  case "$MCP_VERSION" in
    [0-9]*.[0-9]*.[0-9]*) printf '@traceoptix/mcp@%s' "$MCP_VERSION" ;;
    *) printf '@traceoptix/mcp' ;;
  esac
}

# mcp_settings URL LOOPBACK: the client entry, in the mcpServers shape most clients read.
mcp_settings() {
  local_flag=""
  [ "$2" = yes ] && local_flag=',
        "TRACEOPTIX_ALLOW_LOCAL_HTTP": "true"'
  cat <<SETTINGS
{
  "mcpServers": {
    "traceoptix": {
      "command": "npx",
      "args": ["-y", "$(mcp_package)"],
      "env": {
        "TRACEOPTIX_URL": "$1",
        "TRACEOPTIX_PAT": "$TOKEN_PLACEHOLDER"$local_flag
      }
    }
  }
}
SETTINGS
}

# mcp_block LOCAL_URL PUBLIC_URL: LOCAL_URL is empty when this machine cannot reach the proxy on
# loopback (TRACEOPTIX_BIND pinned to another address).
mcp_block() {
  local_url=$1
  public_url=$2
  sign_in=${public_url:-$local_url}
  step "Connect an AI assistant (MCP)"
  cat <<INTRO
TraceOptix lets an AI client (Claude, VS Code, ChatGPT) answer questions from your test history
over MCP: why a build failed and since when, which tests are flaky, what changed between two
runs. With your approval it can also triage, quarantine or link an issue. It acts as you, with
your own token. Test data goes from TraceOptix to the AI client you choose, and from there to
that client's model provider.

The tools run in this installation. Each AI client reaches them through a small local connector,
@traceoptix/mcp, started by the client on the user's own machine (Node.js 22 or later there).
Each user, on their own machine:
  1. Sign in at ${sign_in:-your TraceOptix address}
  2. Create a personal access token: ${sign_in:-<address>}/preferences/personal-access
  3. Add the settings below to the AI client, with your token in place of $TOKEN_PLACEHOLDER.
     Never share a token between people or machines.
INTRO
  if [ -n "$local_url" ]; then
    printf '
-- On this machine (if you use TraceOptix here too) --
'
    mcp_settings "$local_url" yes
    say "TRACEOPTIX_ALLOW_LOCAL_HTTP is safe only because localhost never leaves this machine."
  fi
  printf '
-- On everyone else'"'"'s machine --
'
  case "$public_url" in
    https://*)
      mcp_settings "$public_url" no ;;
    "")
      say "Set the HTTPS address people use first: sh run-setup.sh --url https://traceoptix.example.com"
      say "(README: \"HTTPS on a server\"), then print these settings with: sh run-setup.sh --mcp" ;;
    http://localhost | http://localhost:* | http://127.0.0.1 | http://127.0.0.1:*)
      say "The address is localhost, so only this machine can connect. For other machines, set an"
      say "HTTPS address (README: \"HTTPS on a server\") and run: sh run-setup.sh --mcp" ;;
    *)
      say "$public_url is plain HTTP. The connector refuses it, because the token would cross the"
      say "network unencrypted. Serve TraceOptix over HTTPS (README: \"HTTPS on a server\"), set"
      say "TRACEOPTIX_URL to the https:// address, then run: sh run-setup.sh --mcp" ;;
  esac
  cat <<OUTRO

Claude Desktop, Claude Code and most clients read "mcpServers" as above. VS Code puts the same
entry under "servers" with "type": "stdio". Every client, step by step: ${sign_in:-<address>}/docs/integrations/mcp
OUTRO
}

# mcp_addresses: sets LOCAL_URL and PUBLIC_URL from the flags, .env and (when running) Compose.
mcp_addresses() {
  PUBLIC_URL=${URL:-$(read_env TRACEOPTIX_URL)}
  [ -n "$PUBLIC_URL" ] || PUBLIC_URL=$(read_env AUTH_URL)
  PUBLIC_URL=${PUBLIC_URL%/}
  port=${PORT:-$(read_env TRACEOPTIX_PORT)}
  port=${port:-3000}
  bind=$(read_env TRACEOPTIX_BIND)
  case "${bind:-0.0.0.0}" in
    0.0.0.0 | 127.0.0.1 | localhost | "::" | "[::]") LOCAL_URL="http://localhost:$port" ;;
    *) LOCAL_URL="" ;;
  esac
}

if [ -n "$MCP_ONLY" ]; then
  [ -d "$DIR" ] || fail "no such folder: $DIR"
  cd "$DIR"
  mcp_addresses
  mcp_block "$LOCAL_URL" "$PUBLIC_URL"
  exit 0
fi

# --- 1. Docker ---------------------------------------------------------------------------------

step "Checking Docker"
have docker || fail "Docker is not installed. Install Docker Engine $NEED_ENGINE or later: https://docs.docker.com/engine/install/"
docker info >/dev/null 2>&1 ||
  fail "cannot reach the Docker daemon. Start Docker, or give this user access (add it to the docker group, then log in again)."
engine=$(docker version --format '{{.Server.Version}}' 2>/dev/null || echo 0)
version_ge "$engine" "$NEED_ENGINE" || fail "Docker Engine $engine is too old: $NEED_ENGINE or later is required."
compose_version=$(docker compose version --short 2>/dev/null || echo 0)
[ "$compose_version" != 0 ] || fail "Docker Compose v2 is missing (docker compose). Install the compose plugin, $NEED_COMPOSE or later."
version_ge "$compose_version" "$NEED_COMPOSE" ||
  fail "Docker Compose $compose_version is too old: $NEED_COMPOSE or later is required."
arch=$(docker info --format '{{.Architecture}}' 2>/dev/null || uname -m)
case "$arch" in
  x86_64 | amd64) arch=amd64 ;;
  aarch64 | arm64) arch=arm64 ;;
esac
say "Docker Engine $engine, Compose $compose_version, $arch"

# --- 2. compose.yaml ---------------------------------------------------------------------------

mkdir -p "$DIR"
cd "$DIR"
step "Kit in $(pwd)"
if [ -f compose.yaml ]; then
  say "Using the compose.yaml already here (delete it to download release $VERSION)."
else
  # A real version, not the placeholder. (Not tested against the placeholder itself: the
  # release export rewrites every occurrence of it, including one written here.)
  case "$VERSION" in
    [0-9]*.[0-9]*.[0-9]*) ;;
    *) fail "no compose.yaml here and no release given: pass --version, e.g. --version 1.2.3" ;;
  esac
  say "Downloading release $VERSION"
  download "$RELEASES/v$VERSION/compose.yaml" compose.yaml.part ||
    { rm -f compose.yaml.part; fail "could not download release $VERSION's compose.yaml (does v$VERSION exist?)"; }
  # SHA256SUMS is checked when the release has one and this machine can hash; a mismatch stops.
  if download "$RELEASES/v$VERSION/SHA256SUMS" SHA256SUMS.part 2>/dev/null; then
    want=$(awk '$2 == "compose.yaml" {print $1}' SHA256SUMS.part)
    got=$(sha256_of compose.yaml.part)
    rm -f SHA256SUMS.part
    if [ -n "$want" ] && [ -n "$got" ]; then
      [ "$want" = "$got" ] || { rm -f compose.yaml.part; fail "compose.yaml does not match the release checksum; not using it."; }
      say "Checksum verified."
    fi
  else
    rm -f SHA256SUMS.part
  fi
  mv compose.yaml.part compose.yaml
fi

# --- 3. Settings -------------------------------------------------------------------------------

if [ -n "$PORT" ]; then set_env TRACEOPTIX_PORT "$PORT" && say "Saved TRACEOPTIX_PORT=$PORT to .env"; fi
if [ -n "$URL" ]; then set_env TRACEOPTIX_URL "$URL" && say "Saved TRACEOPTIX_URL=$URL to .env"; fi
compose config --quiet || fail "compose.yaml or .env is not valid (the error is above)."

# --- 4. Images ---------------------------------------------------------------------------------

step "Images"
# Only TraceOptix's own images: the four standard ones are published for every architecture.
for image in $(compose config --images | grep traceoptix- | sort -u); do
  platforms=$(docker manifest inspect "$image" 2>/dev/null | grep '"architecture"' || true)
  if [ -n "$platforms" ] && ! printf '%s' "$platforms" | grep -q "\"$arch\""; then
    fail "$image has no build for $arch. Check the release notes for supported machines."
  fi
done
compose pull || fail "could not download the images (the error is above)."

# --- 5. Start ----------------------------------------------------------------------------------

step "Starting (a few minutes the first time)"
if ! compose up -d --wait --wait-timeout 600; then
  compose ps -a >&2 || true
  fail "not everything started. See which service above, then: docker compose logs <service>"
fi

# Where the proxy was actually published: TRACEOPTIX_BIND may pin it to one address.
binding=$(compose port proxy 3000 2>/dev/null | head -n 1 || true)
published=${binding##*:}
[ -n "$published" ] || published=${PORT:-3000}
host=${binding%:*}
case "$host" in
  "" | 0.0.0.0 | "[::]" | ::) host=127.0.0.1 ;;
esac
if have curl; then
  health=$(curl -fsS "http://$host:$published/api/health" 2>/dev/null || true)
  case "$health" in
    *'"ok"'*) say "Health: ok" ;;
    *) fail "started, but http://$host:$published/api/health did not answer ok: docker compose logs web" ;;
  esac
fi

# --- 6. Sign in --------------------------------------------------------------------------------

step "First administrator"
# Its JSON log lines are for log collectors; the operator needs the plain-text block.
compose logs --no-log-prefix bootstrap-admin 2>/dev/null | grep -v -e '^[[:space:]]*$' -e '^{' || true

address=${URL:-"http://localhost:$published"}
cat <<DONE

TraceOptix is running: open $address
The password above works once; you will choose a new one.

  docker compose ps            what is running
  docker compose logs -f web   follow the app's log
  docker compose down          stop (data and secrets are kept)
  sh run-setup.sh              start again, or upgrade after replacing compose.yaml
  sh run-setup.sh --mcp        show the AI-assistant settings below again

Back up the setup volume with your data: it holds the generated secrets.
DONE

mcp_addresses
[ "$host" = 127.0.0.1 ] && LOCAL_URL="http://localhost:$published" || LOCAL_URL=""
mcp_block "$LOCAL_URL" "$PUBLIC_URL"
