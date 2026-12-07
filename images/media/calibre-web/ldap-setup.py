import os
from pathlib import Path
import secrets
import shutil
import sys

import ldap
from ldap.filter import escape_filter_chars


APP_DIR = "/app/calibre-web-automated"
DB = "/config/app.db"
LIBRARY = "/calibre-library"
PASSWORD_FILE = "/config/ldap-password"


def ldap_settings():
    base = os.environ.get("LDAP_USER_BASE_DN", "ou=people,dc=example,dc=com")
    groups = os.environ.get("LDAP_GROUP_BASE_DN", "ou=groups,dc=example,dc=com")
    password = Path(PASSWORD_FILE).read_text().strip()
    if not password:
        raise ValueError("Core's LDAP service password is empty.")
    return base, groups, password


def attribute(attributes, name):
    values = attributes.get(name) or []
    if not values:
        return ""
    value = values[0]
    return value.decode() if isinstance(value, bytes) else str(value)


def directory_users(base, groups, password):
    host = os.environ.get("LDAP_HOST", "core")
    port = int(os.environ.get("LDAP_PORT", "3890"))
    connection = ldap.initialize(f"ldap://{host}:{port}")
    connection.set_option(ldap.OPT_PROTOCOL_VERSION, 3)
    connection.set_option(ldap.OPT_NETWORK_TIMEOUT, 10)
    connection.set_option(ldap.OPT_TIMEOUT, 10)
    connection.set_option(ldap.OPT_REFERRALS, 0)
    try:
        connection.simple_bind_s("uid=service," + base, password)
        users = {}
        for dn, attributes in connection.search_s(
            base, ldap.SCOPE_SUBTREE, "(objectClass=person)", ["uid", "mail"]
        ):
            if dn is None:
                continue
            name = attribute(attributes, "uid").strip()
            email = attribute(attributes, "mail").strip()
            if name == "service":
                continue
            if not name or not email:
                raise ValueError("Every Calibre-Web directory user must have a username and email.")
            if name in users or email.lower() in {user[0].lower() for user in users.values()}:
                raise ValueError("Duplicate LDAP usernames or emails cannot be synchronized.")
            users[name] = (email, False)
        admin_filter = "(memberOf=" + escape_filter_chars("cn=lldap_admin," + groups) + ")"
        for dn, attributes in connection.search_s(
            base, ldap.SCOPE_SUBTREE, admin_filter, ["uid"]
        ):
            if dn is None:
                continue
            name = attribute(attributes, "uid").strip()
            if name in users:
                users[name] = (users[name][0], True)
        if not any(admin for _, admin in users.values()):
            raise ValueError("An LLDAP administrator with an email is required.")
        return users
    finally:
        connection.unbind_s()


def ensure_app_db():
    if Path(DB).exists():
        return
    source = Path(APP_DIR) / "empty_library" / "app.db"
    if source.is_file():
        shutil.copyfile(source, DB)


def application_config():
    sys.path.insert(0, APP_DIR)
    sys.argv = ["cps", "-p", DB]
    import cps

    cps.cli_param.init()
    cps.ub.init_db(cps.cli_param.settings_path)
    key, error = cps.config_sql.get_encryption_key(os.path.dirname(cps.cli_param.settings_path))
    if error:
        raise RuntimeError(error)
    cps.config_sql.load_configuration(cps.ub.session, key)
    cps.config.init_config(cps.ub.session, key, cps.cli_param)
    return cps.config, cps.ub


def synchronize_users(users, ub):
    from cps import constants
    from werkzeug.security import generate_password_hash

    ub.session.expire_all()
    existing = {user.name: user for user in ub.session.query(ub.User).all()}
    for name, (email, administrator) in users.items():
        user = existing.get(name)
        if user is None:
            user = ub.User(name=name, password="", sidebar_view=constants.ADMIN_USER_SIDEBAR)
            ub.session.add(user)
        user.email = email
        user.role = constants.ADMIN_USER_ROLES if administrator else (
            constants.ROLE_DOWNLOAD | constants.ROLE_VIEWER | constants.ROLE_EDIT_SHELFS
        )
        # Authentication must go through LLDAP; no local fallback password.
        user.password = ""
    for name, user in existing.items():
        if name not in users and not user.role_anonymous():
            user.role = 0
            user.password = generate_password_hash(secrets.token_urlsafe(32))
    ub.session.commit()


def setup():
    base, groups, password = ldap_settings()
    users = directory_users(base, groups, password)
    ensure_app_db()
    Path(APP_DIR, "cps", "cache").mkdir(parents=True, exist_ok=True)
    config, ub = application_config()
    from cps import constants

    config.config_calibre_dir = LIBRARY
    config.config_login_type = constants.LOGIN_LDAP
    config.config_ldap_provider_url = os.environ.get("LDAP_HOST", "core")
    config.config_ldap_port = int(os.environ.get("LDAP_PORT", "3890"))
    config.config_ldap_authentication = 2
    config.config_ldap_serv_username = "uid=service," + base
    config.config_ldap_serv_password_e = password
    config.config_ldap_dn = base
    config.config_ldap_user_object = "(&(objectClass=person)(uid=%s))"
    config.config_ldap_openldap = True
    config.config_anonbrowse = 0
    config.config_public_reg = 0
    config.save()
    synchronize_users(users, ub)
    print("Calibre-Web LDAP authentication and users configured.", flush=True)


if __name__ == "__main__":
    try:
        setup()
    except Exception as error:
        print(f"Calibre-Web LDAP setup failed: {error}", file=sys.stderr)
        raise
