# Custom catalogs

The application has an "upload catalog" button, which can be used to add more application options.
The catalog only contains what is needed to deploy the applications, but not the applications themselves.


### Structure

The ZIP root contains category folders, each holding application folders:

```
apps/<category>/<app>/docker-compose.yaml
```

The `apps/` prefix is optional. Categories are arbitrary, used to group them on the sidebar.

Applications that must not run together share a `singleton-tags` entry in their
`metadata.json`. Only one running application per tag is allowed. For example, all
file browsers use the `file-manager` tag, so starting one blocks the others.

### Deployments

inside the categories, we have the applications.
Each of them are a docker compose configuration, using caddy's labels to manage external access.

More information can be found here:

https://docs.docker.com/compose/

### Images

Bundled applications use images published to Docker Hub; their Compose files do
not build locally. Image build sources live under `images/<category>/<app>/`,
while the catalog folders under `apps/` contain only deployment files such as
Compose, metadata, environment values and documentation.

The `Build catalog images` workflow reads `.github/images.json`, builds only the
images whose listed files changed, and pushes `latest` plus a commit tag for
AMD64 and ARM64.

Compose files interpolate `APP_IMAGE_REGISTRY` (default `frontrider1`) and
`APP_IMAGE_TAG` (default `latest`). Images are published as
`<namespace>/app-manager-<name>`, with the manager itself as
`<namespace>/app-manager`. Override the variables when using a different Docker
Hub namespace or when pinning a specific build. Custom catalogs may still
provide their own `build:` sections.

Setup-managed configuration must be reapplied by the application container on
every start, including Docker restarts. A completed one-shot setup dependency is
not sufficient: Docker does not rerun it when restarting the application.
Catalog defaults and environment values override UI edits to managed settings.
Preserve application data, accounts, bootstrap credentials, and unrelated settings.
Configuration failures must stop startup rather than run with stale settings.

The **Application activity** screen shows catalog applications that are running,
starting, or stopping, and flags failed or paused containers. It refreshes every
three seconds and hides successfully completed setup containers. Start, refresh,
and stop operations remain visible while Docker commands are in progress.
Administrators can open an application's management screen, including logs,
from this screen.

When all of an application's services are stopped, administrators can also
delete its Compose-managed volumes after confirming the irreversible data loss.
External volumes and bind-mounted host data are preserved.

### App metadata

Each application can include an optional `metadata.json` file next to its Compose
configuration:

```json
{
  "website": "https://example.org/",
  "caddy_path": "/example/",
  "protected": false,
  "singleton-tags": ["book-reader"],
  "restart-on-config-change": true,
  "compatibility": {
    "platform": {
      "arm64": true,
      "amd64": true
    },
    "docker_required": false
  },
  "dependencies": [
    {
      "name": "calibre-web",
      "category": "book-reader",
      "required": true
    }
  ]
}
```

- `website` is the official site link shown on the application card.
- `caddy_path` is the same-domain path exposed through Caddy; running applications link to it.
- `protected` marks applications that must not be shut down when the server is overloaded.
- `singleton-tags` is a list of tags that make the application exclusive: starting it blocks every other application that shares a tag. This can be used to block ports, or have applications that share the same paths.
- `restart-on-config-change` indicates that the application should be restarted after configuration or directory changes.
- `compatibility` restricts where the application is shown. `platform` maps architecture names such as `arm64` and `amd64` to booleans; a `false` value hides the app on that architecture. Missing platform entries are treated as compatible. `docker_required` defaults to `false` and hides the app when a real Docker daemon is unavailable. The platform and Docker checks are written to `writable/compatibility.json` and reused until that file is removed.
- `dependencies` lists applications that must be started before this one. `name` matches the app folder or display name, `category` selects the catalog category, and `required` defaults to `true` and controls whether a missing dependency blocks startup. Dependencies are started recursively, and dependencies that are already running are left alone.

### Caddy labels

https://github.com/lucaslorentz/caddy-docker-proxy

### Data volumes

The main thing to watch out for, is that if the user needs to see your files, then it must be on the `localhost_data` volume.
This is mounted to `/data` in the file browser container.
The user accessing it is set to 1000:1000, that is what you need to use if you interact with it.

ONLY use this for files that the user needs to see, otherwise use a different volume for your data, to make it easier to manage it and avoid accidental deletion.


### Authorization
##### LDAP

The main way to authorize users is through the LLDAP service.
Prefer to use the currently logged in user, but there is a service user that can also be used if absolutely necessary.
The password is in the `localhost_global_env` volume, in the `lldap_service_password` file. The name is `service`.

Use this with the current user whenever possible, as it is the simplest solution for a deployment at this scale.

##### Forward auth

When the application does not support ldap, caddy's forward auth can be used.
You won't get permission management, but access is still restricted to the lldap_admin group.

An example for the caddy labels to use:
```yaml
      caddy.7_handle.0_forward_auth: '127.0.0.1:9091'
      caddy.7_handle.0_forward_auth.uri: '/auth/api/authz/forward-auth'
      caddy.7_handle.0_forward_auth.copy_headers: 'Remote-User Remote-Groups Remote-Name Remote-Email'
```

LDAP should be preferred, but this can be used when nothing else is available or compatible.