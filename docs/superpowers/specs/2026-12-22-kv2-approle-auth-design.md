# Design: Vault AppRole authentication for the KV2 secret backend

- Date: 2026-12-22
- Status: Approved in conversation (scope fixed)
- Issue: [lakekeeper/lakekeeper-charts#186](https://github.com/lakekeeper/lakekeeper-charts/issues/186)
- Server counterpart: [lakekeeper/lakekeeper#2452](https://github.com/lakekeeper/lakekeeper/issues/2452), assumed resolved and released together with this chart. Server implementation reviewed at commit `3d468008` on branch `feat/kv2-approle-auth` (`crates/lakekeeper-secrets-kv2/src/config.rs`, `docs/docs/configuration.md`).

## Intent

Users who store Lakekeeper secrets in Vault KV2 with the `userpass` auth method need to switch to Vault AppRole authentication. The chart currently only renders `LAKEKEEPER__KV2__URL`, `USER`, `PASSWORD` and `SECRET_MOUNT`. The server supports AppRole through new environment variables. The chart must expose AppRole as first-class values, render the exact environment the server reads, and reject configurations the server would reject at startup before a Helm release creates Pods that crash-loop.

## Server contract

The server reads these variables for KV2:

| Variable | Values / meaning |
|---|---|
| `LAKEKEEPER__KV2__AUTH_METHOD` | `userpass` (default) or `approle`; lowercase |
| `LAKEKEEPER__KV2__AUTH_MOUNT` | optional Vault auth mount path; server default is the method name; empty is treated as unset |
| `LAKEKEEPER__KV2__USER`, `LAKEKEEPER__KV2__PASSWORD` | userpass credentials; required with `userpass` |
| `LAKEKEEPER__KV2__ROLE_ID`, `LAKEKEEPER__KV2__SECRET_ID` | AppRole credentials; required with `approle` |
| `LAKEKEEPER__KV2__URL`, `LAKEKEEPER__KV2__SECRET_MOUNT` | existing |

At startup the server rejects credentials of the non-selected method (`user`/`password` with `approle`; `role_id`/`secret_id` with `userpass`) and requires credentials of the selected method.

## Goals

- Add typed values under `secretBackend.kv2` for the auth method, optional auth mount, and AppRole credentials (inline and existing-secret reference), documented for helm-docs.
- Render `LAKEKEEPER__KV2__AUTH_METHOD`, conditional `AUTH_MOUNT`, and only the selected method's inline credentials into the `<fullname>-config-envs` Secret.
- Provide `ROLE_ID` / `SECRET_ID` from existing Secrets as `valueFrom.secretKeyRef` env entries in `iceberg-catalog.env.base` (so catalog, db-migration, task-worker and optimize-worker pods get them), and stop rendering `USER` / `PASSWORD` refs for `approle`.
- Fail template rendering with an actionable message for invalid `authMethod`, missing credentials, mixed credentials and empty secret key names when a secret name is set.
- Keep default `userpass` configurations and other secret backends unchanged.

## Non-goals

- No Vault resources, policies, AppRole roles or Secret generation by the chart.
- No runtime validation of Vault reachability or credential validity; the server owns that.
- No auth methods other than `userpass` and `approle`.
- No `Chart.yaml` version, `appVersion` or default image tag bump (chart and server release together; version bumps are handled separately).
- No change to the Postgres secret backend or to `OPABridge` secrets.

## Constraints

- Values are documented with helm-docs `# --` comments in `values.yaml`; `charts/lakekeeper/README.md` is generated with `just update-readme` and must not be edited by hand.
- `charts/lakekeeper/templates/_validations.tpl` is not included anywhere by default. A named validation template only runs when included from a rendered template; the KV2 validation is included at the top of the KV2 block in `templates/config/secret-config-envs.yaml`.
- Validation and KV2 rendering apply only when `secretBackend.type` lowercases to `kv2`; KV2 values left in a `Postgres` configuration are ignored.
- Inline credentials go into the config-envs Secret (consumed via `envFrom`). Existing-secret references go into `env.base` as `valueFrom.secretKeyRef` only when the inline value is empty and the secret name is set, matching the existing user/password pattern.
- Chart changelog entries go under `[Unreleased]` / `### Added`, chart changes only; no server breaking changes or upgrade notes.
- Render tests live in `test/render/run.sh` with `cases/` and `golden/`. `pick()` tests worker/catalog manifests only; the KV2 config Secret needs its own secret render cases.
- Every `just test-render` run must stay green locally and in the `lint-and-test` workflow.

## Approaches considered

1. **Chart values + validation + rendering (chosen).** Typed values, chart renders the exact env contract, and the chart validates the same rules the server enforces. Costs a small validation helper, but turns startup crash-loops into a render error that names the chart field.
2. **Pass-through values only, rely on the server.** Fewer chart changes, but mixed credentials and missing values only fail after install, with server-side config errors and crash-looping Pods. Rejected.
3. **Generic `kv2.extraEnv` list.** No typed values or docs, and users could still create mixed credentials. Rejected.

## Decisions

### Values (`charts/lakekeeper/values.yaml`, `secretBackend.kv2`)

| Key | Default | Purpose |
|---|---|---|
| `authMethod` | `"userpass"` | `userpass` or `approle` |
| `authMount` | `""` | optional Vault auth mount path; empty omitted |
| `roleId` | `""` | inline AppRole role ID |
| `roleIdSecret` | `""` | existing Secret name for the role ID |
| `roleIdSecretKey` | `"role-id"` | key in `roleIdSecret` |
| `secretId` | `""` | inline AppRole secret ID |
| `secretIdSecret` | `""` | existing Secret name for the secret ID |
| `secretIdSecretKey` | `"secret-id"` | key in `secretIdSecret` |

Existing `url`, `user`, `password`, `userSecret`, `userSecretKey`, `passwordSecret`, `passwordSecretKey`, `secretMount` stay. Existing `user` / `password` comments are clarified as userpass-only.

### Environment rendering

- `<fullname>-config-envs` Secret (`templates/config/secret-config-envs.yaml`, KV2 block):
  - always (`kv2`): `URL` (unchanged), `AUTH_METHOD` from `authMethod`, `SECRET_MOUNT` (unchanged)
  - `AUTH_MOUNT` only when `authMount` is non-empty
  - `USER` / `PASSWORD` inline only when `authMethod` is `userpass` and the inline value is non-empty
  - `ROLE_ID` / `SECRET_ID` inline only when `authMethod` is `approle` and the inline value is non-empty
  - values use `toString | b64enc | quote` like neighbors.
- `iceberg-catalog.env.base` (`templates/_helpers.tpl`, KV2 block):
  - for `userpass`: existing `USER` / `PASSWORD` secretKeyRef entries, gated to `userpass`
  - for `approle`: `ROLE_ID` / `SECRET_ID` secretKeyRef entries only when the inline value is empty and the matching secret name is set.
- If both inline and secret-ref values are set for the same credential, the inline value is rendered in the config-envs Secret and no secretKeyRef env entry is rendered (inline wins, matching the existing user/password behavior). This is not an error.

### Validation rules and messages

The named template `iceberg-catalog.validate.kv2` in `_validations.tpl` is included at the top of the KV2 block in `secret-config-envs.yaml` and must emit no output when valid. Checks, in order:

| Condition | `required` message |
|---|---|
| `authMethod` is not `userpass` or `approle` | `secretBackend.kv2.authMethod must be "userpass" or "approle"` |
| `approle` and any of `user`, `password`, `userSecret`, `passwordSecret` non-empty | `secretBackend.kv2.user, password, userSecret and passwordSecret cannot be set when authMethod is approle` |
| `approle` and both `roleId` and `roleIdSecret` empty | `secretBackend.kv2.roleId or secretBackend.kv2.roleIdSecret is required when authMethod is approle` |
| `approle` and both `secretId` and `secretIdSecret` empty | `secretBackend.kv2.secretId or secretBackend.kv2.secretIdSecret is required when authMethod is approle` |
| `approle` and `roleIdSecret` set but `roleIdSecretKey` empty | `secretBackend.kv2.roleIdSecretKey must not be empty when secretBackend.kv2.roleIdSecret is set` |
| `approle` and `secretIdSecret` set but `secretIdSecretKey` empty | `secretBackend.kv2.secretIdSecretKey must not be empty when secretBackend.kv2.secretIdSecret is set` |
| `userpass` and any of `roleId`, `secretId`, `roleIdSecret`, `secretIdSecret` non-empty | `secretBackend.kv2.roleId, secretId, roleIdSecret and secretIdSecret cannot be set when authMethod is userpass` |
| `userpass` and both `user` and `userSecret` empty | `secretBackend.kv2.user or secretBackend.kv2.userSecret is required when authMethod is userpass` |
| `userpass` and both `password` and `passwordSecret` empty | `secretBackend.kv2.password or secretBackend.kv2.passwordSecret is required when authMethod is userpass` |
| `userpass` and `userSecret` set but `userSecretKey` empty | `secretBackend.kv2.userSecretKey must not be empty when secretBackend.kv2.userSecret is set` |
| `userpass` and `passwordSecret` set but `passwordSecretKey` empty | `secretBackend.kv2.passwordSecretKey must not be empty when secretBackend.kv2.passwordSecret is set` |

Default key values (`username`, `password`, `role-id`, `secret-id`) alone never count as credentials and never trigger mixed-credential errors. The chart validates only shape/consistency; it does not require `url` or a valid `secretMount` (unchanged).

### Testing approach

- `test/render/cases/fail-kv2-*.yaml` pin each validation message.
- New `test/render/secret-cases/<name>.yaml` rendered with `--show-only templates/config/secret-config-envs.yaml` and compared against `test/render/golden/<name>.yaml`, so `AUTH_METHOD`, `AUTH_MOUNT`, and inline credential env entries are actually asserted (the existing `pick()` output excludes the config Secret).
- Existing `cases/` golden output covers `env.base` secretKeyRef entries through `catalog-deployment.yaml`; add render cases for AppRole secret refs, userpass secret refs and inline-precedence.
- The existing CI step `Test KV2 secret mount rendering` renders `secretBackend.type=KV2` without credentials; adding validation makes that step fail unless it also sets userpass credentials. Update that step.

## What is left for the implementer

Follow `docs/superpowers/plans/2026-12-22-kv2-approle-auth.md`: values and validation helper + fail cases, env rendering + secret render harness/cases, `env.base` secret refs + catalog golden cases, then the CI step update and changelog entry. Regenerate `README.md` with `just update-readme` and goldens with `UPDATE=1 just test-render` after the implementation changes, reviewing both diffs.

## Assumption / open note

Upgrades that use `helm upgrade --reuse-values` from an older chart may not receive the new `secretBackend.kv2.authMethod` default, in which case validation reports the invalid-method message; such users need `--reset-then-reuse-values`, as with earlier chart additions. No special fallback is added unless requested.
