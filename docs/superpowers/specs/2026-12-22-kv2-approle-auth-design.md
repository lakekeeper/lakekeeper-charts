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
- Fail template rendering with an actionable message for a non-empty invalid `authMethod`, missing credentials (unless supplied through existing catalog environment configuration), mixed credentials and empty secret key names when a secret name is set.
- Treat a missing, `null` or empty `authMethod` as `userpass` (the server default), so `helm upgrade --reuse-values` from an older chart release keeps working.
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
- Effective auth method: a missing key (`nil`), a Helm `null` override (Helm removes the key from values, the same as `--set secretBackend.kv2.authMethod=null`) or an empty string `""` resolves to `userpass`. The chart resolves this once with the named helper `iceberg-catalog.kv2.authMethod`, which pipes `.Values.secretBackend.kv2.authMethod` through Sprig `default "userpass"` (Sprig `default` treats `nil` and `""` as empty and returns any non-empty value unchanged). Validation, the `secret-config-envs.yaml` KV2 block and the `env.base` method gating all use this one effective value. A non-empty value other than `userpass` or `approle` (for example `AppRole` or `foo`) still fails validation.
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
| `authMethod` | `"userpass"` | `userpass` or `approle`; missing or empty resolves to `userpass` |
| `authMount` | `""` | optional Vault auth mount path; empty omitted |
| `roleId` | `""` | inline AppRole role ID |
| `roleIdSecret` | `""` | existing Secret name for the role ID |
| `roleIdSecretKey` | `"role-id"` | key in `roleIdSecret` |
| `secretId` | `""` | inline AppRole secret ID |
| `secretIdSecret` | `""` | existing Secret name for the secret ID |
| `secretIdSecretKey` | `"secret-id"` | key in `secretIdSecret` |

Existing `url`, `user`, `password`, `userSecret`, `userSecretKey`, `passwordSecret`, `passwordSecretKey`, `secretMount` stay. Existing `user` / `password` comments are clarified as userpass-only.

### Environment rendering

- `<fullname>-config-envs` Secret (`templates/config/secret-config-envs.yaml`, KV2 block), using the effective auth method from `iceberg-catalog.kv2.authMethod`:
  - always (`kv2`): `URL` (unchanged), `AUTH_METHOD` from the effective auth method (so missing/empty renders `userpass`), `SECRET_MOUNT` (unchanged)
  - `AUTH_MOUNT` only when `authMount` is non-empty
  - `USER` / `PASSWORD` inline only when the effective method is `userpass` and the inline value is non-empty
  - `ROLE_ID` / `SECRET_ID` inline only when the effective method is `approle` and the inline value is non-empty
  - values use `toString | b64enc | quote` like neighbors.
- `iceberg-catalog.env.base` (`templates/_helpers.tpl`, KV2 block), using the same effective auth method:
  - for effective `userpass` (including missing/empty `authMethod`): existing `USER` / `PASSWORD` secretKeyRef entries
  - for effective `approle`: `ROLE_ID` / `SECRET_ID` secretKeyRef entries only when the inline value is empty and the matching secret name is set.
- If both inline and secret-ref values are set for the same credential, the inline value is rendered in the config-envs Secret and no secretKeyRef env entry is rendered (inline wins, matching the existing user/password behavior). This is not an error.

### Validation rules and messages

The named template `iceberg-catalog.validate.kv2` in `_validations.tpl` is included at the top of the KV2 block in `secret-config-envs.yaml` and must emit no output when valid. It obtains the effective method with `include "iceberg-catalog.kv2.authMethod" .`, so missing, `null` and empty `authMethod` are validated as `userpass` and never hit the invalid-method check. Checks, in order:

| Condition | `required` message |
|---|---|
| effective `authMethod` (missing/empty already resolved to `userpass`) is not `userpass` or `approle` | `secretBackend.kv2.authMethod must be "userpass" or "approle"` |
| `approle` and any of `user`, `password`, `userSecret`, `passwordSecret` non-empty | `secretBackend.kv2.user, password, userSecret and passwordSecret cannot be set when authMethod is approle` |
| `approle` and both `roleId` and `roleIdSecret` empty | `secretBackend.kv2.roleId or secretBackend.kv2.roleIdSecret is required when authMethod is approle` |
| `approle` and both `secretId` and `secretIdSecret` empty | `secretBackend.kv2.secretId or secretBackend.kv2.secretIdSecret is required when authMethod is approle` |
| `approle` and `roleIdSecret` set but `roleIdSecretKey` present and empty | `secretBackend.kv2.roleIdSecretKey must not be empty when secretBackend.kv2.roleIdSecret is set` |
| `approle` and `secretIdSecret` set but `secretIdSecretKey` present and empty | `secretBackend.kv2.secretIdSecretKey must not be empty when secretBackend.kv2.secretIdSecret is set` |
| `userpass` and any of `roleId`, `secretId`, `roleIdSecret`, `secretIdSecret` non-empty | `secretBackend.kv2.roleId, secretId, roleIdSecret and secretIdSecret cannot be set when authMethod is userpass` |
| `userpass` and both `user` and `userSecret` empty | `secretBackend.kv2.user or secretBackend.kv2.userSecret is required when authMethod is userpass` |
| `userpass` and both `password` and `passwordSecret` empty | `secretBackend.kv2.password or secretBackend.kv2.passwordSecret is required when authMethod is userpass` |
| `userpass` and `userSecret` set but `userSecretKey` present and empty | `secretBackend.kv2.userSecretKey must not be empty when secretBackend.kv2.userSecret is set` |
| `userpass` and `passwordSecret` set but `passwordSecretKey` present and empty | `secretBackend.kv2.passwordSecretKey must not be empty when secretBackend.kv2.passwordSecret is set` |

Default key values (`username`, `password`, `role-id`, `secret-id`) alone never count as credentials and never trigger mixed-credential errors. The chart validates only shape/consistency; it does not require `url` or a valid `secretMount` (unchanged).

Missing-credential checks also accept credentials supplied through existing catalog environment configuration, using the helper `iceberg-catalog.kv2.catalogEnvSet`: `catalog.config` where the value's rendered string representation (`toString`) is non-empty for `LAKEKEEPER__KV2__USER`, `LAKEKEEPER__KV2__PASSWORD`, `LAKEKEEPER__KV2__ROLE_ID` or `LAKEKEEPER__KV2__SECRET_ID` (so numeric `0` counts as `"0"`, while a missing, `nil` or empty-string value does not); `catalog.extraEnv` with an entry whose `name`, after `tpl` expansion in the root context, matches (regardless of `value` or `valueFrom`); or any non-empty `catalog.extraEnvFrom`, which is treated as possibly providing the credentials because its contents cannot be inspected. Mixed credentials under `secretBackend.kv2` still fail, and missing credentials still fail when no inline, secret-ref or environment source exists.

Secret key fields resolve through `iceberg-catalog.kv2.secretKey`: a present non-`nil` value is used as-is (including an explicit empty string), and an absent or `nil` (`null`) field uses the documented default. The empty-key checks use `iceberg-catalog.kv2.secretKeyExplicitlyEmpty` and fail only when the secret name is set and the key field is present, non-`nil` and empty.

### Testing approach

- `test/render/cases/fail-kv2-*.yaml` pin each validation message.
- New `test/render/secret-cases/<name>.yaml` rendered with `--show-only templates/config/secret-config-envs.yaml` and compared against `test/render/golden/<name>.yaml`, so `AUTH_METHOD`, `AUTH_MOUNT`, and inline credential env entries are actually asserted (the existing `pick()` output excludes the config Secret). Include positive cases for `authMethod: ""` and `authMethod: null`, both rendering `AUTH_METHOD=userpass` and userpass credentials; there is no fail case for missing/empty `authMethod`.
- Existing `cases/` golden output covers `env.base` secretKeyRef entries through `catalog-deployment.yaml`; add render cases for AppRole secret refs, userpass secret refs, inline-precedence and missing (`authMethod: null`) rendered as userpass secret refs.
- The existing CI step `Test KV2 secret mount rendering` renders `secretBackend.type=KV2` without credentials; adding validation makes that step fail unless it also sets userpass credentials. Update that step.

## What is left for the implementer

Follow `docs/superpowers/plans/2026-12-22-kv2-approle-auth.md`: values, effective-method helper and validation helper + fail cases, env rendering + secret render harness/cases (including missing/empty `authMethod`), `env.base` secret refs + catalog golden cases, then the CI step update and changelog entry. Regenerate `README.md` with `just update-readme` and goldens with `UPDATE=1 just test-render` after the implementation changes, reviewing both diffs.

## Backwards compatibility (`--reuse-values`)

`helm upgrade --reuse-values` from an older chart release may not provide the new `secretBackend.kv2.authMethod` key, and Helm drops a `null` override from values. Both leave `.Values.secretBackend.kv2.authMethod` missing (`nil`); an empty string `""` is also possible from explicit values. Because Sprig `default "userpass"` treats `nil` and `""` as empty, `iceberg-catalog.kv2.authMethod` returns `userpass` for all three, matching the server default. Validation, rendering (`AUTH_METHOD` and method gating) and `env.base` gating use that same effective value, so `--reuse-values` upgrades keep working without `--reset-then-reuse-values`. Non-empty invalid values continue to fail validation.

The new secret-key fields (`userSecretKey`, `passwordSecretKey`, `roleIdSecretKey`, `secretIdSecretKey`) are absent when the merged values come from an older release; Helm coalesces both a missing key and a `null` override to an absent key. Under `--reuse-values`, a stored `null` key can also survive as a present `nil`. Both absent and `nil` keys resolve to their documented defaults through `iceberg-catalog.kv2.secretKey` and do not fail validation, while an explicit non-`nil` empty key still fails validation when its secret name is set. Credentials configured through `catalog.config`, `catalog.extraEnv` or `catalog.extraEnvFrom` on older releases continue to satisfy the missing-credential validation.
