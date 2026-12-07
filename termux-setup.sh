#!/data/data/com.termux/files/usr/bin/bash
#
# termux-setup.sh - install and run app-manager on Termux.
#
# This is intentionally a native Termux install. Docker cannot run on a normal
# (non-rooted) Android device, so catalog applications are deployed through
# compose-overlay's udocker backend. app-manager itself runs as a normal PHP
# application behind PHP-FPM and nginx. Caddy is not installed: the Caddy layer
# lives in the separate minimal-self-host project. If you need TLS, put an
# external Caddy/Tailscale/other proxy in front of APP_MANAGER_URL.
#
# What it does:
#   * installs Termux packages (PHP, Composer, Python, nginx, udocker, ...)
#   * installs app-manager's Composer dependencies
#   * installs compose-overlay in a Python virtual environment
#   * initialises udocker
#   * writes a small docker -> udocker adapter so app-manager's existing
#     container inspection, logs and bulk-stop code keeps working
#   * configures and starts PHP-FPM + nginx as a termux-services (runit) service
#   * creates a Termux:Boot script so everything comes back after a reboot
#
# Usage:
#   LDAP_URI=ldap://your-ldap:3890 bash termux-setup.sh [--no-start]
#
# LDAP is required, but it is provisioned outside this project. Set LDAP_URI to
# the provider that already serves your users; this script only configures the
# app-manager client for it.
#
# Useful environment variables:
#   LDAP_URI                Required. External LDAP URI, e.g. ldap://core:3890
#   APP_MANAGER_URL         Public/local URL, e.g. https://home.example.com/
#                           Default: a local/LAN URL on APP_MANAGER_PORT
#   APP_MANAGER_BIND        Listen address. Default: 0.0.0.0
#   APP_MANAGER_PORT        Listen port. Default: 8080
#   APP_MANAGER_HOME        Source checkout. Default: $HOME/app-manager, or the
#                           checkout containing this script.
#   APP_MANAGER_DATA        State/secrets/volumes. Default: $HOME/.local/share/app-manager
#   APP_MANAGER_REPO        Git URL used when not run from a checkout.
#   APP_MANAGER_REF         Git branch/tag used when cloning. Default: master
#   LDAP_USER_BASE_DN       Default: ou=people,dc=example,dc=com
#   LDAP_GROUP_BASE_DN      Default: ou=groups,dc=example,dc=com
#   LDAP_ADMIN_GROUP        Default: lldap_admin
#   COMPOSE_OVERLAY_REPO    Default: https://github.com/Frontrider/compose-overlay.git
#   COMPOSE_OVERLAY_REF     Default: master
#   COMPOSE_OVERLAY_SRC     Install compose-overlay from a local path instead.
#   APP_IMAGE_REGISTRY      Catalog image namespace. Default: frontrider1
#   APP_IMAGE_TAG           Catalog image tag. Default: latest
#   UDOCKER_EXEC_MODE       udocker execution mode. Default: P1 (try P2 if containers fail)
#   CI_ENVIRONMENT          Default: production

set -Eeuo pipefail

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------

APP_MANAGER_REPO="${APP_MANAGER_REPO:-https://github.com/Frontrider/app-manager.git}"
APP_MANAGER_REF="${APP_MANAGER_REF:-master}"
APP_MANAGER_HOME="${APP_MANAGER_HOME:-$HOME/app-manager}"
APP_MANAGER_DATA="${APP_MANAGER_DATA:-$HOME/.local/share/app-manager}"
APP_MANAGER_PORT="${APP_MANAGER_PORT:-8080}"
APP_MANAGER_BIND="${APP_MANAGER_BIND:-0.0.0.0}"
APP_MANAGER_URL="${APP_MANAGER_URL:-}"
APP_MANAGER_DOMAIN="${APP_MANAGER_DOMAIN:-}"
APP_MANAGER_SERVICE="${APP_MANAGER_SERVICE:-app-manager}"
APP_MANAGER_START="${APP_MANAGER_START:-1}"

LDAP_URI="${LDAP_URI:-}"
LDAP_USER_BASE_DN="${LDAP_USER_BASE_DN:-ou=people,dc=example,dc=com}"
LDAP_GROUP_BASE_DN="${LDAP_GROUP_BASE_DN:-ou=groups,dc=example,dc=com}"
LDAP_USER_ATTRIBUTE="${LDAP_USER_ATTRIBUTE:-uid}"
LDAP_ADMIN_GROUP="${LDAP_ADMIN_GROUP:-lldap_admin}"
LDAP_START_TLS="${LDAP_START_TLS:-false}"
LDAP_TIMEOUT="${LDAP_TIMEOUT:-5}"
SESSION_LIFETIME="${SESSION_LIFETIME:-3600}"

COMPOSE_OVERLAY_REPO="${COMPOSE_OVERLAY_REPO:-https://github.com/Frontrider/compose-overlay.git}"
COMPOSE_OVERLAY_REF="${COMPOSE_OVERLAY_REF:-master}"
COMPOSE_OVERLAY_SRC="${COMPOSE_OVERLAY_SRC:-}"
APP_IMAGE_REGISTRY="${APP_IMAGE_REGISTRY:-frontrider1}"
APP_IMAGE_TAG="${APP_IMAGE_TAG:-latest}"
UDOCKER_EXEC_MODE="${UDOCKER_EXEC_MODE:-P1}"
CI_ENVIRONMENT="${CI_ENVIRONMENT:-production}"

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

if [ -t 1 ]; then
    C_BLUE=$'\033[1;34m'
    C_GREEN=$'\033[1;32m'
    C_YELLOW=$'\033[1;33m'
    C_RED=$'\033[1;31m'
    C_RESET=$'\033[0m'
else
    C_BLUE=""
    C_GREEN=""
    C_YELLOW=""
    C_RED=""
    C_RESET=""
fi

log()  { printf '%s[app-manager]%s %s\n' "$C_BLUE" "$C_RESET" "$*"; }
ok()   { printf '%s[app-manager]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '%s[app-manager]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
die()  { printf '%s[app-manager]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; exit 1; }

usage() {
    sed -n '2,/^set -Eeuo pipefail$/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//'
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --no-start)
            APP_MANAGER_START=0
            shift
            ;;
        *)
            die "Unknown argument: $1 (use --help)"
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Termux checks
# ---------------------------------------------------------------------------

if [ -z "${PREFIX:-}" ] || [ ! -x "${PREFIX}/bin/pkg" ]; then
    die "This script must be run inside Termux (PREFIX/pkg not found)."
fi

TERMUX_PREFIX="$PREFIX"
export PATH="$TERMUX_PREFIX/bin:$PATH"

# Keep the CPU awake while the app and its containers are running. This needs
# the Termux:API app; it is optional.
if command -v termux-wake-lock >/dev/null 2>&1; then
    termux-wake-lock 2>/dev/null || true
fi

case "$APP_MANAGER_PORT" in
    ''|*[!0-9]*)
        die "APP_MANAGER_PORT must be a number."
        ;;
esac
if [ "$APP_MANAGER_PORT" -lt 1 ] || [ "$APP_MANAGER_PORT" -gt 65535 ]; then
    die "APP_MANAGER_PORT must be between 1 and 65535."
fi

detect_lan_ip() {
    if command -v ip >/dev/null 2>&1; then
        ip -4 route get 1.1.1.1 2>/dev/null \
            | sed -n 's/.* src \([0-9][0-9.]*\).*/\1/p' \
            | head -n 1
    fi
}

if [ -z "$APP_MANAGER_URL" ]; then
    default_host="127.0.0.1"
    if [ "$APP_MANAGER_BIND" = "0.0.0.0" ]; then
        detected_host="$(detect_lan_ip || true)"
        if [ -n "$detected_host" ]; then
            default_host="$detected_host"
        fi
    fi
    APP_MANAGER_URL="http://${default_host}:${APP_MANAGER_PORT}/"
fi
case "$APP_MANAGER_URL" in
    http://*|https://*) ;;
    *) APP_MANAGER_URL="http://${APP_MANAGER_URL}" ;;
esac
APP_MANAGER_URL="${APP_MANAGER_URL%/}/"
APP_SCHEME="${APP_MANAGER_URL%%://*}"
if [ -n "$APP_MANAGER_DOMAIN" ]; then
    APP_DOMAIN="$APP_MANAGER_DOMAIN"
else
    APP_DOMAIN="$(printf '%s' "$APP_MANAGER_URL" | sed -e 's#^[a-zA-Z][a-zA-Z0-9+.-]*://##' -e 's#/.*$##')"
fi
if [ -z "$APP_DOMAIN" ]; then
    APP_DOMAIN="127.0.0.1:${APP_MANAGER_PORT}"
fi
if [ "$APP_SCHEME" = "https" ]; then
    HTTPS_ENABLED_VALUE="on"
    COOKIE_SECURE_VALUE="true"
else
    HTTPS_ENABLED_VALUE="off"
    COOKIE_SECURE_VALUE="false"
fi

# LDAP is provisioned outside this project, but it is required: app-manager has
# no local authentication fallback. Refuse to continue without a provider so the
# resulting install cannot silently produce a login page that can never work.
if [ -z "$LDAP_URI" ]; then
    die "LDAP_URI is required. LDAP is outside this script's scope, but app-manager cannot authenticate without it.
Example: LDAP_URI=ldap://core:3890 bash termux-setup.sh"
fi

# Catalog compose files use the upper-case LDAP_HOST / LDAP_PORT values. Derive
# sensible defaults from the LDAP URI, but let explicit LDAP_HOST/LDAP_PORT win.
LDAP_HOST_VALUE="${LDAP_HOST:-127.0.0.1}"
LDAP_PORT_VALUE="${LDAP_PORT:-3890}"
ldap_authority="${LDAP_URI#*://}"
ldap_hostport="${ldap_authority%%/*}"
case "$ldap_hostport" in
    *:*)
        LDAP_HOST_VALUE="${LDAP_HOST:-${ldap_hostport%:*}}"
        LDAP_PORT_VALUE="${LDAP_PORT:-${ldap_hostport##*:}}"
        ;;
    *)
        LDAP_HOST_VALUE="${LDAP_HOST:-$ldap_hostport}"
        if [ "${LDAP_URI%%://*}" = "ldaps" ]; then
            LDAP_PORT_VALUE="${LDAP_PORT:-636}"
        else
            LDAP_PORT_VALUE="${LDAP_PORT:-389}"
        fi
        ;;
esac

# ---------------------------------------------------------------------------
# Packages
# ---------------------------------------------------------------------------

log "Updating Termux package lists"
pkg update -y >/dev/null 2>&1 || warn "pkg update failed; continuing with the current package lists."

log "Installing Termux packages"
if ! pkg install -y \
    bash ca-certificates composer coreutils curl git nginx \
    php python python-pip tar termux-services udocker unzip xz-utils; then
    die "Could not install the required Termux packages."
fi

PYTHON_BIN="$(command -v python3 || command -v python || true)"
[ -n "$PYTHON_BIN" ] || die "Python was not installed."
command -v php >/dev/null 2>&1 || die "PHP was not installed."
command -v php-fpm >/dev/null 2>&1 || die "php-fpm is missing; reinstall the Termux php package."
command -v nginx >/dev/null 2>&1 || die "nginx was not installed."
command -v composer >/dev/null 2>&1 || die "Composer was not installed."
command -v udocker >/dev/null 2>&1 || die "udocker was not installed."
[ -x "$TERMUX_PREFIX/bin/sv" ] || die "termux-services (runit) was not installed."

php -r 'exit(version_compare(PHP_VERSION, "8.2", ">=") ? 0 : 1);' \
    || die "app-manager requires PHP 8.2 or newer. Installed: $(php -r 'echo PHP_VERSION;')"
for ext in intl ldap mbstring zip fileinfo; do
    php -r "exit(extension_loaded('${ext}') ? 0 : 1);" \
        || die "The PHP '${ext}' extension is missing. Reinstall the Termux php package."
done

log "Checking the external LDAP provider"
ldap_check_status=0
LDAP_URI="$LDAP_URI" php -r '
$uri = getenv("LDAP_URI");
$parts = parse_url($uri);
if (!is_array($parts) || empty($parts["host"])) {
    exit(2);
}
$port = $parts["port"] ?? (($parts["scheme"] ?? "") === "ldaps" ? 636 : 389);
$socket = @fsockopen($parts["host"], $port, $errno, $errstr, 3);
if (!$socket) {
    exit(1);
}
fclose($socket);
exit(0);
' || ldap_check_status=$?
case "$ldap_check_status" in
    0)
        ok "LDAP provider is reachable: $LDAP_URI"
        ;;
    2)
        die "LDAP_URI is not a valid LDAP URI: $LDAP_URI"
        ;;
    *)
        warn "LDAP provider is not reachable right now: $LDAP_URI"
        warn "LDAP is required; login will fail until the provider is reachable."
        ;;
esac

# ---------------------------------------------------------------------------
# Source checkout
# ---------------------------------------------------------------------------

prepare_manager_source() {
    local self_dir candidate
    self_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd -P)"
    for candidate in "$self_dir" "$self_dir/.."; do
        if [ -f "$candidate/composer.json" ] && [ -f "$candidate/spark" ]; then
            APP_MANAGER_HOME="$(cd "$candidate" && pwd -P)"
            return 0
        fi
    done

    mkdir -p "$(dirname "$APP_MANAGER_HOME")"
    if [ -d "$APP_MANAGER_HOME/.git" ]; then
        log "Using existing app-manager checkout in $APP_MANAGER_HOME"
    elif [ -e "$APP_MANAGER_HOME" ]; then
        die "$APP_MANAGER_HOME exists but is not a git checkout. Move it or set APP_MANAGER_HOME."
    else
        log "Cloning app-manager into $APP_MANAGER_HOME"
        git clone --depth 1 --branch "$APP_MANAGER_REF" "$APP_MANAGER_REPO" "$APP_MANAGER_HOME"
    fi
    APP_MANAGER_HOME="$(cd "$APP_MANAGER_HOME" && pwd -P)"
}

prepare_manager_source
[ -f "$APP_MANAGER_HOME/composer.json" ] || die "app-manager source is missing composer.json."

mkdir -p "$APP_MANAGER_DATA"
APP_MANAGER_DATA="$(cd "$APP_MANAGER_DATA" && pwd -P)"

APP_MANAGER_WRITABLE="$APP_MANAGER_HOME/writable"
COMPOSE_OVERLAY_DATA="$APP_MANAGER_DATA/compose-overlay"
GLOBAL_ENV_DIR="$APP_MANAGER_DATA/external/global-env"
DATA_DIR="$APP_MANAGER_DATA/external/data"
VENV="$APP_MANAGER_DATA/venv"
COMPOSE_OVERLAY_BIN="$VENV/bin/compose-overlay"
SHIM_BIN="$APP_MANAGER_DATA/bin/docker"
ENV_FILE="$APP_MANAGER_DATA/app-manager.env"
NGINX_DATA="$APP_MANAGER_DATA/nginx"
NGINX_CONF="$NGINX_DATA/nginx.conf"
FPM_CONF="$APP_MANAGER_DATA/php-fpm.conf"
PHP_INI="$APP_MANAGER_DATA/php.ini"
FPM_SOCKET="$TERMUX_PREFIX/tmp/app-manager-fpm.sock"
RUNAPP_LOG_DIR="$APP_MANAGER_DATA/logs/runit"
PUBLIC_DIR="$APP_MANAGER_HOME/public"

# ---------------------------------------------------------------------------
# PHP dependencies and writable directories
# ---------------------------------------------------------------------------

log "Installing app-manager PHP dependencies"
cd "$APP_MANAGER_HOME"
if ! composer install --no-dev --no-interaction --no-progress --prefer-dist --optimize-autoloader; then
    warn "Composer install failed with platform checks; retrying with --ignore-platform-reqs."
    composer install --no-dev --no-interaction --no-progress --prefer-dist --optimize-autoloader --ignore-platform-reqs
fi

for directory in \
    cache logs session uploads debugbar docker compose-overlay settings \
    app-environments app-startup-failures app-deployment-logs app-operations catalog; do
    mkdir -p "$APP_MANAGER_WRITABLE/$directory"
done
chmod -R u+rwX "$APP_MANAGER_WRITABLE"

# ---------------------------------------------------------------------------
# Python, compose-overlay and udocker
# ---------------------------------------------------------------------------

log "Preparing the Python environment"
mkdir -p "$APP_MANAGER_DATA/bin" "$APP_MANAGER_DATA/logs" "$COMPOSE_OVERLAY_DATA"
mkdir -p "$DATA_DIR"/{videos,books,games,music,photos,downloads}
mkdir -p "$GLOBAL_ENV_DIR"
mkdir -p "$NGINX_DATA"/tmp/{client_body,proxy,fastcgi,scgi,uwsgi}
chmod 700 "$APP_MANAGER_DATA" "$APP_MANAGER_DATA/bin"

if [ ! -x "$VENV/bin/python" ]; then
    rm -rf "$VENV"
    "$PYTHON_BIN" -m venv "$VENV" || die "Could not create the Python virtual environment."
fi
if [ ! -x "$VENV/bin/pip" ]; then
    "$VENV/bin/python" -m ensurepip --upgrade >/dev/null 2>&1 \
        || die "The Python virtual environment has no pip."
fi
"$VENV/bin/python" -m pip install --no-cache-dir --upgrade pip setuptools wheel

log "Installing PyYAML"
if ! "$VENV/bin/pip" install --no-cache-dir 'pyyaml>=5.0'; then
    warn "PyYAML has no usable wheel here; installing build tools and retrying."
    pkg install -y clang make libyaml pkg-config >/dev/null 2>&1 || true
    "$VENV/bin/pip" install --no-cache-dir cython || true
    "$VENV/bin/pip" install --no-cache-dir --no-build-isolation 'pyyaml>=5.0' \
        || die "Could not install PyYAML, which compose-overlay requires."
fi

log "Installing compose-overlay"
if [ -n "$COMPOSE_OVERLAY_SRC" ]; then
    "$VENV/bin/pip" install --no-cache-dir "$COMPOSE_OVERLAY_SRC"
else
    overlay_url="$COMPOSE_OVERLAY_REPO"
    case "$overlay_url" in
        git+*) ;;
        *) overlay_url="git+${overlay_url}" ;;
    esac
    "$VENV/bin/pip" install --no-cache-dir "${overlay_url}@${COMPOSE_OVERLAY_REF}"
fi
[ -x "$COMPOSE_OVERLAY_BIN" ] || die "compose-overlay was not installed into $VENV."
"$COMPOSE_OVERLAY_BIN" --version >/dev/null 2>&1 \
    || die "compose-overlay was installed but does not run."

log "Initialising udocker"
udocker install || warn "udocker install reported a problem; continuing."
udocker version >/dev/null 2>&1 || die "udocker is not usable after installation."

# ---------------------------------------------------------------------------
# Global environment volume and shared volume mappings
# ---------------------------------------------------------------------------

log "Preparing shared compose-overlay volumes"
mkdir -p "$COMPOSE_OVERLAY_DATA"
"$PYTHON_BIN" - "$COMPOSE_OVERLAY_DATA/volumes.json" "$DATA_DIR" "$GLOBAL_ENV_DIR" <<'PY_VOLUMES'
import json
import os
import sys

path, data_dir, global_env_dir = sys.argv[1:4]
os.makedirs(os.path.dirname(path), exist_ok=True)
try:
    with open(path, "r", encoding="utf-8") as handle:
        document = json.load(handle)
except (OSError, ValueError):
    document = {}
if not isinstance(document, dict):
    document = {}
document.setdefault("version", 1)
volumes = document.get("volumes")
if not isinstance(volumes, dict):
    volumes = {}
    document["volumes"] = volumes
volumes.setdefault("localhost_data", data_dir)
volumes.setdefault("localhost_global_env", global_env_dir)
with open(path, "w", encoding="utf-8") as handle:
    json.dump(document, handle, indent=2)
    handle.write("\n")
os.chmod(path, 0o600)
PY_VOLUMES

printf '%s\n' "$APP_DOMAIN" > "$GLOBAL_ENV_DIR/domain"
printf '%s\n' "$APP_DOMAIN" > "$GLOBAL_ENV_DIR/DOMAIN"
printf '%s\n' "$HTTPS_ENABLED_VALUE" > "$GLOBAL_ENV_DIR/HTTPS_ENABLED"
printf '%s\n' "$APP_SCHEME" > "$GLOBAL_ENV_DIR/SCHEME"
chmod 600 "$GLOBAL_ENV_DIR/domain" "$GLOBAL_ENV_DIR/DOMAIN" \
    "$GLOBAL_ENV_DIR/HTTPS_ENABLED" "$GLOBAL_ENV_DIR/SCHEME"

# ---------------------------------------------------------------------------
# Local LLDAP
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# Docker CLI adapter
# ---------------------------------------------------------------------------

log "Writing the docker -> udocker adapter"
{
    printf '#!%s\n' "$VENV/bin/python"
    cat <<'PY_DOCKER'
"""Very small docker CLI adapter for app-manager on Termux/udocker.

app-manager uses the Docker CLI only for inspection: ps, inspect, stats, logs
and stop. On Termux the actual lifecycle is handled by compose-overlay/udocker,
so this adapter reads the udocker-compose state files written by
compose-overlay and presents just enough Docker-shaped output for the PHP app.
"""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

COMPOSE_NAMES = (
    "compose.yaml",
    "compose.yml",
    "docker-compose.yaml",
    "docker-compose.yml",
)


def env_path(name: str, default: Path) -> Path:
    value = os.environ.get(name)
    return Path(value).expanduser() if value else default


def writable_root() -> Path:
    value = os.environ.get("APP_MANAGER_WRITABLE")
    if value:
        return Path(value).expanduser()
    return env_path("APP_MANAGER_HOME", Path.home() / "app-manager") / "writable"


def catalog_roots() -> list[Path]:
    roots: list[Path] = []
    apps = os.environ.get("APPS_DIR")
    if apps:
        roots.append(Path(apps).expanduser())
    else:
        roots.append(
            env_path("APP_MANAGER_HOME", Path.home() / "app-manager") / "apps"
        )
    roots.append(writable_root() / "catalog")
    return [root for root in roots if root.is_dir()]


def project_directories():
    seen: set[str] = set()
    for root in catalog_roots():
        try:
            candidates = root.rglob("*")
            for path in candidates:
                if path.name not in COMPOSE_NAMES:
                    continue
                directory = path.parent
                key = str(directory)
                if key in seen:
                    continue
                state_file = directory / ".udocker-compose" / "state.json"
                if not state_file.is_file():
                    continue
                seen.add(key)
                yield directory, state_file
        except OSError:
            continue


def read_json(path: Path, default):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return default


def slug(value: str) -> str:
    return re.sub(r"[^a-z0-9_-]+", "-", value.lower()).strip("-")


def process_alive(path: Path):
    try:
        pid = int(path.read_text().strip())
    except (OSError, ValueError):
        return None, False
    if pid <= 0:
        return pid, False
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return pid, False
    except PermissionError:
        return pid, True
    except OSError:
        return pid, False
    return pid, True


def containers() -> list[dict]:
    result: list[dict] = []
    for directory, state_file in project_directories():
        state = read_json(state_file, {})
        if not isinstance(state, dict):
            continue
        for service, info in state.items():
            if not isinstance(info, dict):
                continue
            service = str(service)
            name = info.get("container_name")
            if not isinstance(name, str) or not name:
                name = f"{directory.name}_{service}"

            suffix = "_" + service
            project = (
                name[: -len(suffix)]
                if name.endswith(suffix)
                else "localhost-" + slug(directory.name)
            )

            pid, alive = process_alive(
                directory / ".udocker-compose" / "pids" / f"{service}.pid"
            )
            try:
                exit_code = int(info.get("last_exit_code", 0))
            except (TypeError, ValueError):
                exit_code = 0
            init = service.endswith("-init") or service == "init"

            if alive:
                state_obj = {
                    "Status": "running",
                    "Running": True,
                    "Paused": False,
                    "Restarting": False,
                    "OOMKilled": False,
                    "Dead": False,
                    "Pid": pid or 0,
                    "ExitCode": 0,
                    "Error": "",
                    "StartedAt": "",
                    "FinishedAt": "",
                }
                restart = "no" if init else "always"
            else:
                state_obj = {
                    "Status": "dead" if (not init and exit_code != 0) else "exited",
                    "Running": False,
                    "Paused": False,
                    "Restarting": False,
                    "OOMKilled": False,
                    "Dead": False,
                    "Pid": 0,
                    "ExitCode": 0 if init else exit_code,
                    "Error": "",
                    "StartedAt": "",
                    "FinishedAt": "",
                }
                restart = "no" if init else "always"

            compose_file = next(
                (directory / name for name in COMPOSE_NAMES if (directory / name).is_file()),
                directory / "compose.yaml",
            )
            labels = {
                "com.docker.compose.project": project,
                "com.docker.compose.service": service,
                "com.docker.compose.oneoff": "False",
                "com.docker.compose.container-number": "1",
                "com.docker.compose.project.working_dir": str(directory),
                "com.docker.compose.project.config_files": str(compose_file),
            }
            result.append(
                {
                    "id": name,
                    "name": name,
                    "project": project,
                    "service": service,
                    "image": str(info.get("image") or ""),
                    "labels": labels,
                    "state": state_obj,
                    "restart": restart,
                    "directory": directory,
                }
            )
    return result


def render(fmt: str, container: dict) -> str:
    values = {
        "{{.ID}}": container["id"],
        "{{.Names}}": container["name"],
        "{{.Name}}": container["name"],
        "{{.Image}}": container["image"],
        "{{.State}}": container["state"]["Status"],
        "{{.Status}}": container["state"]["Status"],
        "{{.Project}}": container["project"],
        "{{.Service}}": container["service"],
        "{{.Labels}}": ",".join(
            f"{key}={value}" for key, value in container["labels"].items()
        ),
    }
    output = fmt
    for key, value in values.items():
        output = output.replace(key, value)
    return output.replace("\\t", "\t").replace("\\n", "\n")


def cmd_ps(args: list[str]) -> int:
    show_all = False
    quiet = False
    fmt = None
    filters: list[str] = []

    index = 0
    while index < len(args):
        arg = args[index]
        if arg in ("--all", "-a"):
            show_all = True
        elif arg in ("--quiet", "-q"):
            quiet = True
        elif arg == "--format":
            index += 1
            fmt = args[index] if index < len(args) else None
        elif arg.startswith("--format="):
            fmt = arg.split("=", 1)[1]
        elif arg in ("--filter", "-f"):
            index += 1
            filters.append(args[index] if index < len(args) else "")
        elif arg.startswith("--filter="):
            filters.append(arg.split("=", 1)[1])
        index += 1

    matches: list[dict] = []
    for container in containers():
        if not show_all and container["state"]["Status"] != "running":
            continue
        keep = True
        for item in filters:
            if not item.startswith("label="):
                continue
            expression = item[len("label=") :]
            if "=" in expression:
                key, value = expression.split("=", 1)
                if container["labels"].get(key) != value:
                    keep = False
                    break
            elif expression not in container["labels"]:
                keep = False
                break
        if keep:
            matches.append(container)

    if quiet:
        for container in matches:
            print(container["id"])
        return 0

    if fmt is None:
        fmt = "{{.ID}}\t{{.Image}}\t{{.Status}}\t{{.Names}}"
    for container in matches:
        print(render(fmt, container))
    return 0


def full_inspect(container: dict) -> dict:
    return {
        "Id": container["id"],
        "Name": "/" + container["name"],
        "Config": {
            "Image": container["image"],
            "Labels": container["labels"],
        },
        "State": container["state"],
        "HostConfig": {"RestartPolicy": {"Name": container["restart"]}},
    }


def render_inspect(fmt: str, container: dict) -> str:
    values = {
        "{{json .Id}}": json.dumps(container["id"]),
        "{{json .Name}}": json.dumps("/" + container["name"]),
        "{{json .Config.Labels}}": json.dumps(container["labels"]),
        "{{json .State}}": json.dumps(container["state"]),
        "{{json .HostConfig.RestartPolicy.Name}}": json.dumps(container["restart"]),
        "{{json .Image}}": json.dumps(container["image"]),
    }
    output = fmt
    for key, value in values.items():
        output = output.replace(key, value)
    return output.replace("\\t", "\t").replace("\\n", "\n")


def cmd_inspect(args: list[str]) -> int:
    fmt = None
    ids: list[str] = []

    index = 0
    while index < len(args):
        arg = args[index]
        if arg in ("--format", "-f"):
            index += 1
            fmt = args[index] if index < len(args) else None
        elif arg.startswith("--format="):
            fmt = arg.split("=", 1)[1]
        elif arg.startswith("-"):
            pass
        else:
            ids.append(arg)
        index += 1

    by_id = {container["id"]: container for container in containers()}
    found = [by_id[item] for item in ids if item in by_id]

    if fmt is None:
        if not found:
            print("[]")
            return 0
        print(json.dumps([full_inspect(item) for item in found], indent=2))
        return 0

    for container in found:
        print(render_inspect(fmt, container))
    return 0


def cmd_stats(args: list[str]) -> int:
    # udocker does not expose per-container CPU/memory here. Returning no rows
    # leaves the app's stats aggregation empty instead of failing the page.
    return 0


def cmd_logs(args: list[str]) -> int:
    tail = None
    container_id = None

    index = 0
    while index < len(args):
        arg = args[index]
        if arg == "--tail":
            index += 1
            value = args[index] if index < len(args) else ""
            tail = int(value) if value.isdigit() else None
        elif arg.startswith("--tail="):
            value = arg.split("=", 1)[1]
            tail = int(value) if value.isdigit() else None
        elif arg in ("--timestamps", "-t", "--follow", "-f", "--details"):
            pass
        elif arg.startswith("-"):
            pass
        else:
            container_id = arg
        index += 1

    if not container_id:
        print("docker-shim: logs requires a container", file=sys.stderr)
        return 1

    for container in containers():
        if container["id"] != container_id:
            continue
        log_path = (
            container["directory"]
            / ".udocker-compose"
            / "logs"
            / f"{container['service']}.log"
        )
        try:
            text = log_path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            print("No logs available.")
            return 0
        lines = text.splitlines()
        if tail is not None:
            lines = lines[-tail:] if tail > 0 else []
        if lines:
            print("\n".join(lines))
        return 0

    print(f"docker-shim: no container named {container_id}", file=sys.stderr)
    return 1


def cmd_stop(args: list[str]) -> int:
    ids = [arg for arg in args if not arg.startswith("-")]
    if not ids:
        return 0

    by_id = {container["id"]: container for container in containers()}
    targets: list[tuple[Path, str]] = []
    for container_id in ids:
        container = by_id.get(container_id)
        if container is None:
            continue
        target = (container["directory"], container["project"])
        if target not in targets:
            targets.append(target)

    if not targets:
        return 0

    compose_bin = os.environ.get("COMPOSE_OVERLAY_BIN") or shutil.which("compose-overlay")
    if not compose_bin:
        print("docker-shim: compose-overlay was not found", file=sys.stderr)
        return 1

    status = 0
    for directory, project in targets:
        environment = os.environ.copy()
        environment["COMPOSE_OVERLAY_COMPOSE"] = "udocker"
        completed = subprocess.run(
            [compose_bin, "--project-name", project, "-C", str(directory), "down"],
            env=environment,
        )
        if completed.returncode != 0:
            status = completed.returncode
    return status


def main(argv: list[str]) -> int:
    if not argv:
        print("docker-shim: no command", file=sys.stderr)
        return 1

    command = argv[0]
    rest = argv[1:]

    if command in ("ps", "container"):
        if command == "container" and rest and rest[0] == "ls":
            return cmd_ps(rest[1:])
        return cmd_ps(rest)
    if command == "inspect":
        return cmd_inspect(rest)
    if command == "stats":
        return cmd_stats(rest)
    if command == "logs":
        return cmd_logs(rest)
    if command == "stop":
        return cmd_stop(rest)
    if command in ("version", "--version", "-v"):
        print("Docker version 27.0.0-termux-shim, build udocker")
        return 0
    if command == "compose":
        print(
            "docker-shim: use compose-overlay directly for compose commands",
            file=sys.stderr,
        )
        return 1

    print(f"docker-shim: unsupported command: {command}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
PY_DOCKER
} > "$SHIM_BIN"
chmod 755 "$SHIM_BIN"

# ---------------------------------------------------------------------------
# Environment file used by PHP-FPM, the service and the helper scripts
# ---------------------------------------------------------------------------

log "Writing the runtime environment"
{
    printf '# Generated by termux-setup.sh. Do not edit by hand.\n'
    printf 'export %s=%q\n' "PATH" "$TERMUX_PREFIX/bin:$VENV/bin:$HOME/.local/bin:$PATH"
    printf 'export %s=%q\n' "CI_ENVIRONMENT" "$CI_ENVIRONMENT"
    printf 'export %s=%q\n' "APP_MANAGER_HOME" "$APP_MANAGER_HOME"
    printf 'export %s=%q\n' "APP_MANAGER_DATA" "$APP_MANAGER_DATA"
    printf 'export %s=%q\n' "APP_MANAGER_WRITABLE" "$APP_MANAGER_WRITABLE"
    printf 'export %s=%q\n' "APP_MANAGER_SERVICE" "$APP_MANAGER_SERVICE"
    printf 'export %s=%q\n' "APP_MANAGER_URL" "$APP_MANAGER_URL"
    printf 'export %s=%q\n' "APP_MANAGER_BIND" "$APP_MANAGER_BIND"
    printf 'export %s=%q\n' "APP_MANAGER_PORT" "$APP_MANAGER_PORT"
    printf 'export %s=%q\n' "APPS_DIR" "$APP_MANAGER_HOME/apps"
    printf 'export %s=%q\n' "DOMAIN_DIRECTORY" "$GLOBAL_ENV_DIR"
    printf 'export %s=%q\n' "DOMAIN" "$APP_DOMAIN"
    printf 'export %s=%q\n' "HTTPS_ENABLED" "$HTTPS_ENABLED_VALUE"
    printf 'export %s=%q\n' "APP_SCHEME" "$APP_SCHEME"
    printf 'export %s=%q\n' "app_baseURL" "$APP_MANAGER_URL"
    printf 'export %s=%q\n' "app_indexPage" ""
    printf 'export %s=%q\n' "cookie_secure" "$COOKIE_SECURE_VALUE"
    printf 'export %s=%q\n' "cookie_httponly" "true"
    printf 'export %s=%q\n' "cookie_samesite" "Lax"
    printf 'export %s=%q\n' "session_driver" "CodeIgniter\\Session\\Handlers\\FileHandler"
    printf 'export %s=%q\n' "session_savePath" "$APP_MANAGER_WRITABLE/session"
    printf 'export %s=%q\n' "session_expiration" "$SESSION_LIFETIME"
    printf 'export %s=%q\n' "session_regenerateDestroy" "true"
    printf 'export %s=%q\n' "ldap_uri" "$LDAP_URI"
    printf 'export %s=%q\n' "ldap_userBaseDN" "$LDAP_USER_BASE_DN"
    printf 'export %s=%q\n' "ldap_groupBaseDN" "$LDAP_GROUP_BASE_DN"
    printf 'export %s=%q\n' "ldap_userAttribute" "$LDAP_USER_ATTRIBUTE"
    printf 'export %s=%q\n' "ldap_adminGroup" "$LDAP_ADMIN_GROUP"
    printf 'export %s=%q\n' "ldap_startTLS" "$LDAP_START_TLS"
    printf 'export %s=%q\n' "ldap_timeout" "$LDAP_TIMEOUT"
    printf 'export %s=%q\n' "ldap_sessionLifetime" "$SESSION_LIFETIME"
    printf 'export %s=%q\n' "LDAP_HOST" "$LDAP_HOST_VALUE"
    printf 'export %s=%q\n' "LDAP_PORT" "$LDAP_PORT_VALUE"
    if [ -n "${LLDAP_URL:-}" ]; then
        printf 'export %s=%q\n' "LLDAP_URL" "$LLDAP_URL"
    fi
    printf 'export %s=%q\n' "LDAP_USER_BASE_DN" "$LDAP_USER_BASE_DN"
    printf 'export %s=%q\n' "LDAP_GROUP_BASE_DN" "$LDAP_GROUP_BASE_DN"
    printf 'export %s=%q\n' "LDAP_USER_ATTRIBUTE" "$LDAP_USER_ATTRIBUTE"
    printf 'export %s=%q\n' "LDAP_ADMIN_GROUP" "$LDAP_ADMIN_GROUP"
    printf 'export %s=%q\n' "LLDAP_ADMIN_GROUP" "$LDAP_ADMIN_GROUP"
    printf 'export %s=%q\n' "LDAP_START_TLS" "$LDAP_START_TLS"
    printf 'export %s=%q\n' "LDAP_TIMEOUT" "$LDAP_TIMEOUT"
    printf 'export %s=%q\n' "DOCKER_BIN" "$SHIM_BIN"
    printf 'export %s=%q\n' "DOCKER_CONFIG" "$APP_MANAGER_WRITABLE/docker"
    printf 'export %s=%q\n' "COMPOSE_OVERLAY_BIN" "$COMPOSE_OVERLAY_BIN"
    printf 'export %s=%q\n' "COMPOSE_OVERLAY_DATA" "$COMPOSE_OVERLAY_DATA"
    printf 'export %s=%q\n' "COMPOSE_OVERLAY_COMPOSE" "udocker"
    printf 'export %s=%q\n' "UDOCKER_COMPOSE_EXECMODE" "$UDOCKER_EXEC_MODE"
    printf 'export %s=%q\n' "APP_IMAGE_REGISTRY" "$APP_IMAGE_REGISTRY"
    printf 'export %s=%q\n' "APP_IMAGE_TAG" "$APP_IMAGE_TAG"
    printf 'export %s=%q\n' "DATA_VOLUME" "localhost_data"
    printf 'export %s=%q\n' "GLOBAL_ENV_VOLUME" "localhost_global_env"
    printf 'export %s=%q\n' "CADDY_NETWORK" "localhost_internal"
    printf 'export %s=%q\n' "PUID" "1000"
    printf 'export %s=%q\n' "PGID" "1000"
    printf 'export %s=%q\n' "TZ" "${TZ:-UTC}"
    printf 'export %s=%q\n' "KOMGA_API_KEY" ""
    printf 'export %s=%q\n' "SVDIR" "$TERMUX_PREFIX/var/service"
    printf 'export %s=%q\n' "LOGDIR" "$TERMUX_PREFIX/var/log"
    printf 'export %s=%q\n' "TMPDIR" "$TERMUX_PREFIX/tmp"
} > "$ENV_FILE"
chmod 600 "$ENV_FILE"

# ---------------------------------------------------------------------------
# PHP-FPM, php.ini and nginx configuration
# ---------------------------------------------------------------------------

subst_file() {
    local file="$1"
    shift
    "$PYTHON_BIN" - "$file" "$@" <<'PY_SUBST'
import sys

path = sys.argv[1]
pairs = sys.argv[2:]
with open(path, "r", encoding="utf-8") as handle:
    text = handle.read()
for index in range(0, len(pairs), 2):
    text = text.replace(pairs[index], pairs[index + 1])
with open(path, "w", encoding="utf-8") as handle:
    handle.write(text)
PY_SUBST
}

log "Writing PHP-FPM, php.ini and nginx configuration"

cat > "$PHP_INI" <<'PHP_INI_EOF'
expose_php = Off
display_errors = Off
log_errors = On
error_log = @LOG_DIR@/php-error.log
memory_limit = 256M
upload_max_filesize = 50M
post_max_size = 52M
max_execution_time = 0
opcache.enable = 1
opcache.revalidate_freq = 0
date.timezone = UTC
PHP_INI_EOF
subst_file "$PHP_INI" "@LOG_DIR@" "$APP_MANAGER_DATA/logs"

cat > "$FPM_CONF" <<'FPM_CONF_EOF'
[global]
error_log = @LOG_DIR@/php-fpm.log
log_level = notice
daemonize = no

[www]
; Termux runs as an unprivileged Android user. Empty user/group and socket
; owner directives keep FPM from trying to resolve or chown to "nobody".
user =
group =
listen = @FPM_SOCKET@
listen.owner =
listen.group =
listen.mode = 0666
clear_env = no
pm = ondemand
pm.max_children = 4
pm.process_idle_timeout = 10s
pm.max_requests = 500
request_terminate_timeout = 0
catch_workers_output = yes
chdir = @APP_MANAGER_HOME@
php_admin_value[error_log] = @LOG_DIR@/php-error.log
php_admin_flag[log_errors] = on
php_admin_value[display_errors] = Off
php_admin_value[expose_php] = Off
php_admin_value[memory_limit] = 256M
php_admin_value[upload_max_filesize] = 50M
php_admin_value[post_max_size] = 52M
php_admin_value[max_execution_time] = 0
php_admin_value[opcache.enable] = 1
php_admin_value[opcache.revalidate_freq] = 0
FPM_CONF_EOF
subst_file "$FPM_CONF" \
    "@LOG_DIR@" "$APP_MANAGER_DATA/logs" \
    "@FPM_SOCKET@" "$FPM_SOCKET" \
    "@APP_MANAGER_HOME@" "$APP_MANAGER_HOME"

cat > "$NGINX_CONF" <<'NGINX_CONF_EOF'
worker_processes 1;
pid @NGINX_DATA@/nginx.pid;
error_log stderr warn;

events {
    worker_connections 256;
}

http {
    include @PREFIX@/etc/nginx/mime.types;
    default_type application/octet-stream;
    access_log off;
    sendfile on;
    keepalive_timeout 65;
    client_max_body_size 52m;

    client_body_temp_path @NGINX_DATA@/tmp/client_body;
    proxy_temp_path @NGINX_DATA@/tmp/proxy;
    fastcgi_temp_path @NGINX_DATA@/tmp/fastcgi;
    uwsgi_temp_path @NGINX_DATA@/tmp/uwsgi;
    scgi_temp_path @NGINX_DATA@/tmp/scgi;

    server {
        listen @APP_MANAGER_BIND@:@APP_MANAGER_PORT@;
        server_name _;
        root @PUBLIC_DIR@;
        index index.php;

        location / {
            try_files $uri $uri/ /index.php?$query_string;
        }

        location ~ \.php$ {
            try_files $uri =404;
            fastcgi_split_path_info ^(.+?\.php)(/.*)$;
            include @PREFIX@/etc/nginx/fastcgi_params;
            fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
            fastcgi_param DOCUMENT_ROOT $document_root;
            fastcgi_param PATH_INFO $fastcgi_path_info;
            fastcgi_param HTTPS off;
            fastcgi_param HTTP_PROXY "";
            fastcgi_pass unix:@FPM_SOCKET@;
            fastcgi_read_timeout 3600s;
            fastcgi_send_timeout 3600s;
        }

        location ~ /\. {
            deny all;
        }
    }
}
NGINX_CONF_EOF
subst_file "$NGINX_CONF" \
    "@NGINX_DATA@" "$NGINX_DATA" \
    "@PREFIX@" "$TERMUX_PREFIX" \
    "@APP_MANAGER_BIND@" "$APP_MANAGER_BIND" \
    "@APP_MANAGER_PORT@" "$APP_MANAGER_PORT" \
    "@PUBLIC_DIR@" "$PUBLIC_DIR" \
    "@FPM_SOCKET@" "$FPM_SOCKET"

php-fpm -t -y "$FPM_CONF" -c "$PHP_INI" >/dev/null \
    || die "PHP-FPM configuration test failed ($FPM_CONF)."
nginx -t -c "$NGINX_CONF" -p "$NGINX_DATA" >/dev/null 2>&1 \
    || die "nginx configuration test failed ($NGINX_CONF)."

# ---------------------------------------------------------------------------
# termux-services (runit) service
# ---------------------------------------------------------------------------

SERVICE_DIR="$TERMUX_PREFIX/var/service/$APP_MANAGER_SERVICE"
mkdir -p "$SERVICE_DIR/log"

cat > "$SERVICE_DIR/run" <<'SERVICE_RUN_EOF'
#!@PREFIX@/bin/bash
set -eu

. "@ENV_FILE@"
exec 2>&1
cd "@APP_MANAGER_HOME@"

rm -f "@FPM_SOCKET@"

php-fpm -F -y "@FPM_CONF@" -c "@PHP_INI@" &
fpm_pid=$!
sleep 1
if ! kill -0 "$fpm_pid" 2>/dev/null; then
    wait "$fpm_pid" || true
    exit 1
fi

nginx -c "@NGINX_CONF@" -p "@NGINX_DATA@" -g "daemon off;" &
nginx_pid=$!

trap 'kill "$fpm_pid" "$nginx_pid" 2>/dev/null || true' TERM INT

while kill -0 "$fpm_pid" 2>/dev/null && kill -0 "$nginx_pid" 2>/dev/null; do
    sleep 5
done

kill "$fpm_pid" "$nginx_pid" 2>/dev/null || true
wait || true
exit 1
SERVICE_RUN_EOF
subst_file "$SERVICE_DIR/run" \
    "@PREFIX@" "$TERMUX_PREFIX" \
    "@ENV_FILE@" "$ENV_FILE" \
    "@APP_MANAGER_HOME@" "$APP_MANAGER_HOME" \
    "@FPM_CONF@" "$FPM_CONF" \
    "@PHP_INI@" "$PHP_INI" \
    "@NGINX_CONF@" "$NGINX_CONF" \
    "@NGINX_DATA@" "$NGINX_DATA" \
    "@FPM_SOCKET@" "$FPM_SOCKET"
chmod 755 "$SERVICE_DIR/run"

cat > "$SERVICE_DIR/log/run" <<'SERVICE_LOG_EOF'
#!@PREFIX@/bin/bash
set -eu
mkdir -p "@RUNAPP_LOG_DIR@"
exec @PREFIX@/bin/svlogd -tt "@RUNAPP_LOG_DIR@"
SERVICE_LOG_EOF
subst_file "$SERVICE_DIR/log/run" \
    "@PREFIX@" "$TERMUX_PREFIX" \
    "@RUNAPP_LOG_DIR@" "$RUNAPP_LOG_DIR"
chmod 755 "$SERVICE_DIR/log/run"

# ---------------------------------------------------------------------------
# Start/stop helpers and Termux:Boot hook
# ---------------------------------------------------------------------------

cat > "$APP_MANAGER_DATA/start.sh" <<'START_SCRIPT_EOF'
#!@PREFIX@/bin/bash
set -eu
. "@ENV_FILE@"

if ! command -v sv >/dev/null 2>&1; then
    exit 1
fi
if ! sv status "$APP_MANAGER_SERVICE" >/dev/null 2>&1; then
    (service-daemon start >/dev/null 2>&1 &) || true
    sleep 2
fi
sv-enable "$APP_MANAGER_SERVICE" >/dev/null 2>&1 || true
sv up "$APP_MANAGER_SERVICE" >/dev/null 2>&1 || true
START_SCRIPT_EOF
subst_file "$APP_MANAGER_DATA/start.sh" \
    "@PREFIX@" "$TERMUX_PREFIX" \
    "@ENV_FILE@" "$ENV_FILE"
chmod 755 "$APP_MANAGER_DATA/start.sh"

cat > "$APP_MANAGER_DATA/stop.sh" <<'STOP_SCRIPT_EOF'
#!@PREFIX@/bin/bash
set -eu
. "@ENV_FILE@"

if command -v sv >/dev/null 2>&1; then
    sv down "$APP_MANAGER_SERVICE" >/dev/null 2>&1 || true
fi
STOP_SCRIPT_EOF
subst_file "$APP_MANAGER_DATA/stop.sh" \
    "@PREFIX@" "$TERMUX_PREFIX" \
    "@ENV_FILE@" "$ENV_FILE"
chmod 755 "$APP_MANAGER_DATA/stop.sh"

mkdir -p "$HOME/.termux/boot"
cat > "$HOME/.termux/boot/app-manager" <<'BOOT_SCRIPT_EOF'
#!@PREFIX@/bin/sh
export PATH="@PREFIX@/bin:$PATH"
export SVDIR="@PREFIX@/var/service"
export LOGDIR="@PREFIX@/var/log"
if command -v termux-wake-lock >/dev/null 2>&1; then
    termux-wake-lock 2>/dev/null || true
fi
(service-daemon start >/dev/null 2>&1 &) || true
sleep 2
exec "@APP_MANAGER_DATA/start.sh"
BOOT_SCRIPT_EOF
subst_file "$HOME/.termux/boot/app-manager" \
    "@PREFIX@" "$TERMUX_PREFIX" \
    "@APP_MANAGER_DATA@" "$APP_MANAGER_DATA"
chmod 755 "$HOME/.termux/boot/app-manager"

# ---------------------------------------------------------------------------
# Start everything
# ---------------------------------------------------------------------------

wait_for_url() {
    local url="$1"
    local attempts="${2:-60}"
    local index
    for ((index = 1; index <= attempts; index++)); do
        if curl -fsS --max-time 3 "$url" >/dev/null 2>&1; then
            return 0
        fi
        sleep 2
    done
    return 1
}

start_app_manager() {
    export SVDIR="$TERMUX_PREFIX/var/service"
    export LOGDIR="$TERMUX_PREFIX/var/log"

    if ! "$TERMUX_PREFIX/bin/sv" status "$APP_MANAGER_SERVICE" >/dev/null 2>&1; then
        ( "$TERMUX_PREFIX/bin/service-daemon" start >/dev/null 2>&1 & ) || true
        sleep 2
    fi

    "$TERMUX_PREFIX/bin/sv-enable" "$APP_MANAGER_SERVICE" >/dev/null 2>&1 || true
    "$TERMUX_PREFIX/bin/sv" restart "$APP_MANAGER_SERVICE" >/dev/null 2>&1 \
        || "$TERMUX_PREFIX/bin/sv" up "$APP_MANAGER_SERVICE" >/dev/null 2>&1 \
        || true

    if wait_for_url "http://127.0.0.1:${APP_MANAGER_PORT}/login" 60; then
        ok "app-manager is answering on http://127.0.0.1:${APP_MANAGER_PORT}/"
    else
        warn "app-manager did not answer yet."
        warn "Check:    sv status $APP_MANAGER_SERVICE"
        warn "Service:  $RUNAPP_LOG_DIR/current"
        warn "PHP-FPM:  $APP_MANAGER_DATA/logs/php-fpm.log"
        warn "PHP:      $APP_MANAGER_DATA/logs/php-error.log"
    fi
}

if [ "$APP_MANAGER_START" = "1" ]; then
    start_app_manager
else
    log "Skipping startup because APP_MANAGER_START=0."
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

echo
ok "Termux setup complete."
echo "  App URL:       $APP_MANAGER_URL"
echo "  Listen:        $APP_MANAGER_BIND:$APP_MANAGER_PORT"
echo "  Source:        $APP_MANAGER_HOME"
echo "  Data:          $APP_MANAGER_DATA"
echo "  Environment:   $ENV_FILE"
echo "  Service logs:  $RUNAPP_LOG_DIR/current"
echo
echo "  Start/stop:    $APP_MANAGER_DATA/start.sh"
echo "                 $APP_MANAGER_DATA/stop.sh"
echo "  Service:       sv status $APP_MANAGER_SERVICE"
echo

echo "  LDAP:          $LDAP_URI (external; not installed by this script)"
echo

echo "  Caddy is intentionally not installed. Point an external reverse proxy"
echo "  at http://127.0.0.1:${APP_MANAGER_PORT} if you need TLS or a public hostname."
echo "  If you access this from another device, set APP_MANAGER_URL to the URL you"
echo "  actually use, e.g. APP_MANAGER_URL=http://192.168.1.10:${APP_MANAGER_PORT}/."
echo "  Install the Termux:Boot app if you want the boot hook to run automatically."
echo
if [ "$APP_MANAGER_START" = "1" ]; then
    echo "  Open $APP_MANAGER_URL and sign in with your LDAP account."
else
    echo "  Run $APP_MANAGER_DATA/start.sh when you are ready to start everything."
fi
