# Release notes

## 0.2.1

- Document how to choose a version for each pull request. No runtime changes.

## 0.2.0

- Customize blocked URL responses with a Rack block on the mount.
- Authenticate built-in Active Storage actions in controller context and prevent caching of authenticated responses with `authenticate_active_storage`.

## 0.1.0

- Block `nul_byte`, `invalid_path_encoding`, `exposed_files`, `php`, `wordpress` and `parent_segment` by default when mounted.
- Support per-rule exceptions, reporting, disabling and local `match.request_guard` notifications.
- Add opt-in access checks for built-in Active Storage reads and writes.
