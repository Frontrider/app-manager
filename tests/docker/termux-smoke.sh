#!/bin/sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$root"
image="${1:-app-manager-termux-test:latest}"
container="app-manager-termux-smoke-$$"

cleanup() {
    docker rm -f "$container" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker build -f docker/termux/Dockerfile -t "$image" "$root"
docker run -d --name "$container" "$image" >/dev/null

ready=false
for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    if docker exec "$container" curl -fsS --max-time 3 http://127.0.0.1:8080/login >/dev/null 2>&1; then
        ready=true
        break
    fi
    sleep 2
done
[ "$ready" = true ]

docker exec "$container" sh -ec '
    . "$APP_MANAGER_DATA/app-manager.env"
    [ "$(id -u)" = 1000 ]
    [ "$PREFIX" = /data/data/com.termux/files/usr ]
    [ -d "$PREFIX" ]
    [ "$COMPOSE_OVERLAY_COMPOSE" = udocker ]
    command -v php >/dev/null
    command -v php-fpm >/dev/null
    command -v nginx >/dev/null
    command -v composer >/dev/null
    command -v udocker >/dev/null
    command -v sv >/dev/null
    command -v compose-overlay >/dev/null
'

docker exec "$container" php -r '
foreach (["intl", "ldap", "mbstring", "zip", "fileinfo"] as $extension) {
    if (! extension_loaded($extension)) {
        fwrite(STDERR, "Missing extension: " . $extension . PHP_EOL);
        exit(1);
    }
}
exit(version_compare(PHP_VERSION, "8.2", ">=") ? 0 : 1);
'

docker exec "$container" curl -fsS http://127.0.0.1:8080/login | grep -q 'name="username"'
# This exercises Catalog through APPS_DIR and the docker shim's "ps" path.
docker exec "$container" curl -fsS http://127.0.0.1:8080/sidebar | grep -q 'Documentation'

# The docker shim written by termux-setup.sh reads udocker-compose state. This
# fixture does not need udocker itself; it checks the shape the PHP app uses.
docker exec "$container" sh -ec '
    set -eu
    . "$APP_MANAGER_DATA/app-manager.env"
    [ "$DOCKER_BIN" = "$APP_MANAGER_DATA/bin/docker" ]
    app_dir="$APPS_DIR/other/termux-smoke"
    rm -rf "$app_dir"
    trap "rm -rf \"$app_dir\"" 0
    mkdir -p "$app_dir/.udocker-compose/pids" "$app_dir/.udocker-compose/logs"
    printf "services: {}\n" > "$app_dir/compose.yaml"
    printf "%s\n" "$$" > "$app_dir/.udocker-compose/pids/web.pid"
    printf "%s\n" "{\"web\":{\"container_name\":\"termux-smoke_web\",\"image\":\"busybox:latest\",\"last_exit_code\":0}}" \
        > "$app_dir/.udocker-compose/state.json"
    printf "hello from web\n" > "$app_dir/.udocker-compose/logs/web.log"
    "$DOCKER_BIN" ps --format "{{.Names}}\t{{.Status}}" | grep -q "termux-smoke_web.*running"
    "$DOCKER_BIN" inspect --format "{{json .Config.Labels}}" termux-smoke_web \
        | grep -q "com.docker.compose.project.*termux-smoke"
    "$DOCKER_BIN" inspect --format "{{json .Config.Labels}}" termux-smoke_web \
        | grep -q "com.docker.compose.service.*web"
    "$DOCKER_BIN" logs --tail 10 termux-smoke_web | grep -q "hello from web"
'

docker exec "$container" sh -ec '
    . "$APP_MANAGER_DATA/app-manager.env"
    compose-overlay --version
    udocker version >/dev/null
    "$DOCKER_BIN" version | grep -q "termux-shim"
'
