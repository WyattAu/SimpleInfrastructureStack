# ocis -> ferro parity checklist (parallel run)

Started 2026-12-21. ferro-server runs on services01 and is publicly served
at <https://ferro.wyattau.com> via a deterministic file router
(`ferro-web` -> <http://192.168.0.136:8081,> priority 100) because the
traefik docker-provider event misses made the label router unreliable.

## Verified so far (no login needed)

| Check | Result |
|---|---|
| Server starts on services01 (data dir, OIDC env, cedar) | OK |
| `/healthz` public | 200 |
| WebDAV `PROPFIND /` | 401 auth challenge (service alive) |
| Web UI at `/` | HTML shell 200 (`--static-dir /ui` CLI flag required; env alone is ignored) |
| UI assets | BROKEN in image `:latest`: index.html references `/ui/web-*` JS/WASM but the image ships only icons+html (find / -name 'web-*' = none) - blank screen in browsers |
| REST API | 401 auth challenge |
| Postgres sidecar | healthy |

## Needs an authenticated browser session (operator)

1. Log in at <https://ferro.wyattau.com> (keycloak OIDC, `company-realm`).
2. Web UI loads (Leptos) - file browser, search.
3. Upload / download / rename / share a file via the UI.
4. WebDAV with a real client (rclone/desktop) on the same account.
5. WOPI: open a document in Collabora from ferro (office.wyattau.com).
6. CalDAV/CardDAV if used.
7. Compare against the ocis usage inventory (what cloud.wyattau.com is

   actually used for).

## Cutover (only after parity holds)

1. Stop ocis stack on services01 (rollback: start it).
2. Bulk-copy `appdata/storage` (18.4G) into ferro via its import/WebDAV

   (content-addressed, checksums free) - or keep ocis data as the source
   and sync user-by-user.

3. Recreate shares/permissions.
4. Point cloud.wyattau.com at ferro (or retire the hostname).
5. ocis read-only 2 weeks -> retire stack, reclaim 18G.

## Known gaps to close first

- ferro image tag is `latest` (the pinned `prod-20260905` no longer exists

  in the registry) - repin when a versioned tag is published.

- The ferro healthcheck uses `wget`, which the image does not contain:

  health stays "starting" forever. Replace with a tool the image has.

- The NAS ferro dogfood instance is gone (image GC) - services01 is now

  the only ferro deployment.
