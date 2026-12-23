#!/usr/local/bin/python
import os
import re
import secrets
import tempfile

import yaml


def required_domain() -> str:
    domain = os.environ.get("DOMAIN", "").strip()
    if not domain:
        raise SystemExit("DOMAIN is not set.")
    if not re.fullmatch(
        r"[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?"
        r"(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)*",
        domain,
    ):
        raise SystemExit("The global environment domain is invalid.")
    return domain


def read_password(path: str) -> str:
    if not os.path.isfile(path):
        raise SystemExit(
            f"The Synapse database password file is missing or empty: {path}"
        )
    try:
        with open(path, encoding="utf-8") as handle:
            password = handle.read().rstrip("\r\n")
    except OSError as error:
        raise SystemExit(
            f"The Synapse database password file is not readable: {path}: {error}"
        ) from error
    if not password:
        raise SystemExit(
            f"The Synapse database password file is missing or empty: {path}"
        )
    return password


def write_private(path: str, contents: str) -> None:
    directory = os.path.dirname(path) or "."
    os.makedirs(directory, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=".tmp-", dir=directory)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(contents)
        os.chmod(temporary, 0o600)
        os.replace(temporary, path)
    except BaseException:
        if os.path.exists(temporary):
            os.unlink(temporary)
        raise


def load_or_create_secret(path: str) -> str:
    try:
        with open(path, encoding="utf-8") as handle:
            value = handle.read().strip()
    except FileNotFoundError:
        value = ""
    if value:
        return value
    value = secrets.token_hex(32)
    write_private(path, value + "\n")
    return value

def main() -> None:
    domain = required_domain()
    scheme = "http" if os.environ.get("HTTPS_ENABLED", "on") == "off" else "https"
    public_baseurl = f"{scheme}://{domain}/"

    password_file = os.environ.get(
        "SYNAPSE_DB_PASSWORD_FILE", "/data/synapse/secrets/synapse_db_password"
    )
    database_password = read_password(password_file)

    config_dir = "/data/synapse/config"
    config_path = "/data/synapse/config/homeserver.yaml"
    data_dir = "/data/synapse/data"
    http_port = 8008
    
    report_stats = (
        os.environ.get("SYNAPSE_REPORT_STATS", "no").strip().lower() == "yes"
    )
    postgres_user = os.environ.get("POSTGRES_USER", "synapse")
    postgres_db = os.environ.get("POSTGRES_DB", "synapse")
    postgres_host = os.environ.get("POSTGRES_HOST", "synapse-db")
    postgres_port = int(os.environ.get("POSTGRES_PORT", "5432"))

    media_store_path = "/data/synapse/data/media"
    os.makedirs(media_store_path, exist_ok=True)
    log_config_path = "/data/synapse/config/log.config"
    log_config = {
        "version": 1,
        "formatters": {
            "precise": {
                "format": (
                    "%(asctime)s - %(name)s - %(lineno)d - "
                    "%(levelname)s - %(message)s"
                ),
            },
        },
        "handlers": {
            "console": {
                "class": "logging.StreamHandler",
                "formatter": "precise",
            },
        },
        "loggers": {"synapse.storage.SQL": {"level": "INFO"}},
        "root": {"level": "INFO", "handlers": ["console"]},
        "disable_existing_loggers": False,
    }
    write_private(log_config_path, yaml.safe_dump(log_config, sort_keys=False))

    macaroon_secret = load_or_create_secret(
        os.path.join(data_dir, f"{domain}.macaroon.key")
    )

    config = {}
    if os.path.exists(config_path):
        with open(config_path, encoding="utf-8") as handle:
            existing = yaml.safe_load(handle) or {}
        if not isinstance(existing, dict):
            raise SystemExit("Synapse configuration must be a YAML mapping.")
        config.update(existing)


    ldap_user_base_dn = "ou=people,dc=example,dc=com"
    ldap_service_dn = "uid=service," + ldap_user_base_dn

    config["server_name"] = domain
    config["pid_file"] = os.path.join(data_dir, "homeserver.pid")
    config["web_client"] = False
    config["soft_file_limit"] = 0
    config["log_config"] = log_config_path
    config["public_baseurl"] = public_baseurl
    config["serve_server_wellknown"] = True
    config["suppress_key_server_warning"] = True
    config["signing_key_path"] = os.path.join(data_dir, f"{domain}.signing.key")
    config["media_store_path"] = media_store_path
    config["max_upload_size"] = os.environ.get("SYNAPSE_MAX_UPLOAD_SIZE", "50M")
    config["url_preview_enabled"] = False
    config["ip_range_whitelist"] = [
        "100.64.0.0/10",
        "fd7a:115c:a1e0::/48",
    ]
    config["enable_registration"] = False
    config["enable_registration_without_verification"] = False
    config["macaroon_secret_key"] = macaroon_secret
    config["report_stats"] = report_stats
    config["enable_metrics"] = report_stats
    config["password_config"] = {"enabled": True}

    rtc_registration = "/data/synapse/config/lk-jwt-service-registration.yaml"
    app_services = config.get("app_service_config_files")
    if not isinstance(app_services, list):
        app_services = []
    app_services = [
        path for path in app_services if path != rtc_registration
    ]
    if os.path.isfile(rtc_registration):
        app_services.append(rtc_registration)
    if app_services:
        config["app_service_config_files"] = app_services
    else:
        config.pop("app_service_config_files", None)

    experimental_features = config.get("experimental_features")
    if not isinstance(experimental_features, dict):
        experimental_features = {}
    experimental_features.update({
        "msc3266_enabled": True,
        "msc4143_enabled": True,
        "msc4222_enabled": True,
        "msc4502_enabled": True,
        "msc4512_enabled": True,
    })
    config["experimental_features"] = experimental_features
    config["max_event_delay_duration"] = "24h"
    config["rc_message"] = {"per_second": 0.5, "burst_count": 30}
    config["rc_delayed_event_mgmt"] = {"per_second": 1, "burst_count": 20}
    config["matrix_rtc"] = {
        "transports": [
            {
                "type": "m.livekit",
                "url": f"wss://{domain}/livekit/sfu",
                "livekit_service_url": f"https://{domain}/livekit/jwt",
            },
            {
                "type": "livekit",
                "url": f"wss://{domain}/livekit/sfu",
                "livekit_service_url": f"https://{domain}/livekit/jwt",
            },
        ],
        "advertise_msc4195_stable": True,
    }
    config["trusted_key_servers"] = [
        {
            "server_name": "matrix.org",
            "verify_keys": {
                "ed25519:auto": (
                    "Noi6WqcDj0QmPxCNQqgezwTlBKrfqehY1u2FyWP9uYw"
                ),
            },
        },
    ]
    config["database"] = {
        "name": "psycopg2",
        "args": {
            "user": postgres_user,
            "password": database_password,
            "database": postgres_db,
            "host": postgres_host,
            "port": postgres_port,
            "cp_min": 5,
            "cp_max": 10,
        },
    }
    config["listeners"] = [{
        "port": http_port,
        "tls": False,
        "bind_addresses": ["0.0.0.0"],
        "type": "http",
        "x_forwarded": True,
        "resources": [
            {"names": ["client"], "compress": True},
            {"names": ["federation"], "compress": False},
        ],
    }]

    modules = config.get("modules")
    if not isinstance(modules, list):
        modules = []
    modules = [
        module
        for module in modules
        if not (
            isinstance(module, dict)
            and module.get("module") == "ldap_auth_provider.LdapAuthProviderModule"
        )
    ]
    modules.append({
        "module": "ldap_auth_provider.LdapAuthProviderModule",
        "config": {
            "enabled": True,
            "mode": "search",
            "uri": "ldaps://core:6360",
            "base": ldap_user_base_dn,
            "attributes": {
                "uid": "uid",
                "name": "displayName",
                "mail": "mail",
            },
            "bind_dn": ldap_service_dn,
            "bind_password_file": "/global-env/lldap_service_password",
            "filter": "(objectClass=person)",
        },
    })
    config["modules"] = modules

    write_private(config_path, yaml.safe_dump(config, sort_keys=False))


if __name__ == "__main__":
    main()
