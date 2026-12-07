#!/usr/bin/env python3

import json
import os
import re
import sys
import urllib.error
import urllib.request


def fail(message):
    print(message, file=sys.stderr)
    sys.exit(1)


def request(url, path, payload, token=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    req = urllib.request.Request(
        url + path,
        data=json.dumps(payload).encode(),
        headers=headers,
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=5) as response:
        return json.loads(response.read().decode() or "{}")


url = (os.environ.get("LLDAP_URL") or "http://core:17170").rstrip("/")
admin_group = os.environ.get("LLDAP_ADMIN_GROUP") or "lldap_admin"
username = (os.environ.get("username") or "").strip()
password = os.environ.get("password") or ""

if not re.fullmatch(r"[A-Za-z0-9_.-]+", username):
    fail("Invalid LDAP username.")
if not password:
    fail("Missing LDAP password.")

try:
    login = request(url, "/auth/simple/login", {
        "username": username,
        "password": password,
    })
except (urllib.error.URLError, TimeoutError, ValueError):
    fail("LDAP authentication failed.")

token = login.get("token")
if not isinstance(token, str) or token == "":
    fail("LDAP authentication failed.")

try:
    result = request(url, "/api/graphql", {
        "variables": {"id": username},
        "query": "query($id:String!){user(userId:$id){displayName groups{displayName}}}",
    }, token)
except (urllib.error.URLError, TimeoutError, ValueError):
    fail("LDAP user lookup failed.")

user = (result.get("data") or {}).get("user") or {}
groups = {
    group.get("displayName")
    for group in user.get("groups") or []
    if isinstance(group, dict)
}
display_name = user.get("displayName") or username

print("name = " + display_name)
print("group = system-admin" if admin_group in groups else "group = system-users")
print("local_only = false")
