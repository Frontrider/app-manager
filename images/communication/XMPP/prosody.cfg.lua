-- Prosody configuration managed by the app catalog.

-- Prosody 13 provides a sandboxed Lua table for configuration. Fall back to
-- the classic globals if an older configuration environment is used.
local Lua = Lua or { os = os, assert = assert }

local function env(name, default)
    local value = Lua.os.getenv(name)
    if value == nil or value == "" then
        return default
    end
    return value
end

local function split(value)
    local result = {}
    if value == nil or value == "" then
        return result
    end
    for part in value:gmatch("[^,]+") do
        result[#result + 1] = part
    end
    return result
end

local domain = Lua.assert(Lua.os.getenv("PROSODY_DOMAIN"), "PROSODY_DOMAIN is not set")
local public_domain = env("PROSODY_PUBLIC_DOMAIN", domain)
local scheme = env("PROSODY_SCHEME", "https")

-- Community modules are installed here by the image. The stock configuration
-- is replaced, so the path must be declared explicitly.
plugin_paths = { "/etc/prosody/modules" }

admins = split(Lua.os.getenv("PROSODY_ADMINS"))

authentication = "ldap"
ldap_base = Lua.assert(Lua.os.getenv("PROSODY_LDAP_BASE"), "PROSODY_LDAP_BASE is not set")
ldap_server = Lua.assert(Lua.os.getenv("PROSODY_LDAP_SERVER"), "PROSODY_LDAP_SERVER is not set")
ldap_rootdn = Lua.assert(Lua.os.getenv("PROSODY_LDAP_ROOTDN"), "PROSODY_LDAP_ROOTDN is not set")
ldap_password = Lua.assert(Lua.os.getenv("PROSODY_LDAP_PASSWORD"), "PROSODY_LDAP_PASSWORD is not set")
ldap_filter = "(&(uid=$user)(objectClass=person))"
ldap_scope = "subtree"
ldap_mode = "bind"
ldap_tls = (env("PROSODY_LDAP_TLS", "false") == "true")

allow_registration = false
c2s_require_encryption = false
allow_unencrypted_plain_auth = true
-- The VPN provides transport encryption. There is no TLS listener and Prosody
-- does not have certificates. Dialback authenticates federated domains.
s2s_require_encryption = false
s2s_secure_auth = false
consider_bosh_secure = false
consider_websocket_secure = false
local private_networks = {
    "127.0.0.1",
    "::1",
    "10.0.0.0/8",
    "172.16.0.0/12",
    "192.168.0.0/16",
}
trusted_proxies = private_networks

-- Plaintext client-to-server listener. Caddy proxies raw TCP to this port;
-- there is no TLS and no PROXY protocol on the client path.
c2s_ports = { 5222 }
c2s_direct_tls_ports = {}
-- Server-to-server federation for the private overlay.
s2s_ports = { 5269 }
s2s_direct_tls_ports = {}
http_ports = { 5280 }
http_interfaces = { "*" }
https_ports = {}
http_host = domain
http_external_url = scheme .. "://" .. public_domain .. "/prosody/"

modules_enabled = {
    "disco",
    "roster",
    "saslauth",
    "dialback",
    "blocklist",
    "bookmarks",
    "carbons",
    "limits",
    "pep",
    "private",
    "smacks",
    "vcard4",
    "vcard_legacy",
    "account_activity",
    "cloud_notify",
    "csi_simple",
    "ping",
    "time",
    "uptime",
    "version",
    "admin_adhoc",
    "admin_shell",
    "bosh",
    "websocket",
    "http_altconnect",
    "mam",
    "offline",
}

modules_disabled = {
    "register",
    "invites_register",
    -- Plaintext-only deployment: never advertise STARTTLS or direct TLS.
    "tls",
}

limits = {
    c2s = { rate = "10kb/s" },
    s2sin = { rate = "30kb/s" },
}

log = {
    info = "*console",
}

VirtualHost(domain)

Component("conference." .. domain) "muc"
modules_enabled = { "muc_mam" }
muc_room_default_public_jids = false

Component("upload." .. domain) "http_file_share"
http_file_share_size_limit = 64 * 1024 * 1024
http_paths = { file_share = "/share" }
