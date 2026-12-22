# KV2 Vault AppRole Authentication Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the Lakekeeper Helm chart authenticate to Vault KV2 with AppRole: chart values, exact `LAKEKEEPER__KV2__*` env rendering, secret-reference env entries, validation errors, tests, docs and changelog.

**Architecture:** Values under `secretBackend.kv2` are validated by a named template (`iceberg-catalog.validate.kv2`) included from the KV2 block of `templates/config/secret-config-envs.yaml`. One named helper (`iceberg-catalog.kv2.authMethod`) resolves the effective auth method (missing, `null` or empty means `userpass`) and is used by validation, rendering and env gating. Inline credentials and auth method/mount are rendered into the `<fullname>-config-envs` Secret; secret references become `secretKeyRef` entries in `iceberg-catalog.env.base` so every workload Pod gets them. Render tests cover validation failures, the config Secret content and catalog env output.

**Tech Stack:** Helm 3 chart templates (Go templates), helm-docs, bash render tests (`test/render/run.sh`), GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-22-kv2-approle-auth-design.md`

## Global Constraints

- Do not change `charts/lakekeeper/Chart.yaml` version, `appVersion`, or default image tags in `charts/lakekeeper/templates/_helpers.tpl`; chart and server are released together.
- Server env contract: `LAKEKEEPER__KV2__AUTH_METHOD` (`userpass` default or `approle`, lowercase), `LAKEKEEPER__KV2__AUTH_MOUNT` (optional, omitted when empty), `LAKEKEEPER__KV2__ROLE_ID`, `LAKEKEEPER__KV2__SECRET_ID`, existing `URL`, `USER`, `PASSWORD`, `SECRET_MOUNT`.
- Validation and KV2 rendering run only when `secretBackend.type` lowercases to `kv2`.
- Effective auth method: a missing (`nil`), `null` override or empty `""` `secretBackend.kv2.authMethod` resolves to `userpass` (server default), so `helm upgrade --reuse-values` from an older chart keeps working. The chart resolves it once with the named helper `iceberg-catalog.kv2.authMethod` using Sprig `default "userpass"` (Sprig treats `nil` and `""` as empty; Helm removes a `null` override from values, leaving the key missing). Validation, `secret-config-envs.yaml` rendering/gating and `env.base` gating all call this helper; non-empty values other than `userpass`/`approle` still fail validation.
- `charts/lakekeeper/templates/_validations.tpl` is not auto-included; the validation helper must be included from the rendered KV2 block in `secret-config-envs.yaml`, and must emit no output when valid.
- `charts/lakekeeper/README.md` is generated from `values.yaml` and `README.md.gotmpl`: edit `# --` comments in `values.yaml` and run `just update-readme`.
- Changelog: add only under `[Unreleased]` -> `### Added` in `charts/lakekeeper/Changelog.md`, chart changes only (no Lakekeeper server breaking changes/upgrade notes).
- Do not use `UPDATE=1 just test-render` to create goldens before the implementation step; create tests/cases first, run them to see them fail, then implement, then regenerate goldens and review the diff.
- Tests run with `just test-render` (runs `test/render/run.sh`); `UPDATE=1 just test-render` rewrites goldens.

## Review Focus

- A missing or empty `authMethod` (`authMethod: null` / `--set secretBackend.kv2.authMethod=null`, which Helm removes from values, or `authMethod: ""`) must behave exactly as `userpass`: validation passes, the config Secret renders `LAKEKEEPER__KV2__AUTH_METHOD=userpass`, and the workload env uses userpass secret refs. (Task 2 `secret-kv2-auth-method-empty.yaml` and `secret-kv2-auth-method-null.yaml`; Task 3 `kv2-auth-method-null-userpass-refs.yaml`.)
- A non-empty `authMethod` in the wrong case (for example `AppRole`) or an unknown value (for example `foo`) must still fail the render with the message naming both accepted values, not reach the server. (Task 1 fail case `fail-kv2-invalid-auth-method.yaml` uses `AppRole`.)
- KV2 values present while `secretBackend.type` is `Postgres` must not fail the render and must produce no `LAKEKEEPER__KV2__*` entries. (Task 2 `secret-kv2-ignored-when-postgres.yaml`.)
- Setting both an inline credential and its secret reference (for example `roleId` and `roleIdSecret`) must render the inline value in the config Secret and no duplicate `secretKeyRef` env entry in the workload env; inline wins without an error. (Task 3 `kv2-approle-inline-takes-precedence.yaml`.)
- Leftover credentials of the non-selected method (inline or secret name) and a secret name set with an empty key (`userSecretKey: ""`, `roleIdSecretKey: ""`, ...) must fail the render with the specific message instead of producing a misconfigured Pod; default key values with empty secret names must not trigger mixed-credential errors. (Task 1 fail cases `fail-kv2-approle-with-userpass-creds.yaml`, `fail-kv2-userpass-with-approle-creds.yaml`, `fail-kv2-userpass-empty-secret-key.yaml`, `fail-kv2-approle-empty-secret-key.yaml`; Task 3 approle/userpass cases run with default key values present.)

---

### Task 1: KV2 AppRole values and credential validation

**Files:**
- Modify: `charts/lakekeeper/values.yaml`
- Modify: `charts/lakekeeper/README.md` (generated)
- Modify: `charts/lakekeeper/templates/_helpers.tpl`
- Modify: `charts/lakekeeper/templates/_validations.tpl`
- Modify: `charts/lakekeeper/templates/config/secret-config-envs.yaml`
- Test: `test/render/cases/fail-kv2-invalid-auth-method.yaml`
- Test: `test/render/cases/fail-kv2-userpass-missing-user.yaml`
- Test: `test/render/cases/fail-kv2-userpass-missing-password.yaml`
- Test: `test/render/cases/fail-kv2-approle-missing-role-id.yaml`
- Test: `test/render/cases/fail-kv2-approle-missing-secret-id.yaml`
- Test: `test/render/cases/fail-kv2-approle-with-userpass-creds.yaml`
- Test: `test/render/cases/fail-kv2-userpass-with-approle-creds.yaml`
- Test: `test/render/cases/fail-kv2-userpass-empty-secret-key.yaml`
- Test: `test/render/cases/fail-kv2-approle-empty-secret-key.yaml`

**Interfaces:**
- Consumes: none (existing `secretBackend.kv2` values).
- Produces: values `secretBackend.kv2.authMethod` (default `"userpass"`), `authMount` (`""`), `roleId`, `roleIdSecret`, `roleIdSecretKey` (`"role-id"`), `secretId`, `secretIdSecret`, `secretIdSecretKey` (`"secret-id"`); named template `iceberg-catalog.kv2.authMethod` taking the root context and returning the effective method string (`userpass` when the value is missing, `null` or `""`, otherwise the given value unchanged); named template `iceberg-catalog.validate.kv2` taking the root context, using the effective method, and emitting no output when valid.

- [ ] **Step 1: Add the new KV2 values to `charts/lakekeeper/values.yaml`**

In the `secretBackend.kv2` block add, immediately after `url`, the `authMethod` and `authMount` keys with helm-docs `# --` comments:

```yaml
    # -- authentication method for Vault KV2: "userpass" or "approle". A missing or empty value uses "userpass".
    authMethod: "userpass"
    # -- path of the Vault authentication mount. Leave empty to use the default mount of the selected method (`userpass` or `approle`).
    authMount: ""
```

Change the existing `user` and `password` comments to say they are used when the effective `authMethod` is `"userpass"`:

```yaml
    # -- user name for authentication, used when the effective `authMethod` is "userpass"
    user: ""
    # -- password for authentication, used when the effective `authMethod` is "userpass"
    # consider using a secret for the password
    password: ""
```

After `passwordSecretKey`, add the AppRole keys:

```yaml
    # -- Vault AppRole role ID for authentication, used when `authMethod` is "approle"
    # consider using a secret for the role ID
    roleId: ""
    # -- the name of a pre-created secret containing the Vault AppRole role ID
    roleIdSecret: ""
    # -- the key within `kv2.roleIdSecret` containing the role ID string
    roleIdSecretKey: "role-id"
    # -- Vault AppRole secret ID for authentication, used when `authMethod` is "approle"
    # consider using a secret for the secret ID
    secretId: ""
    # -- the name of a pre-created secret containing the Vault AppRole secret ID
    secretIdSecret: ""
    # -- the key within `kv2.secretIdSecret` containing the secret ID string
    secretIdSecretKey: "secret-id"
```

- [ ] **Step 2: Write the nine failing render cases**

Each file in `test/render/cases/` starts with `# expect: <message>` on line 1, then values. All nine set `secretBackend.type: KV2`; write the `secretBackend` block below. The cases must render before validation exists, so the test harness reports "rendered, expected an error".

`fail-kv2-invalid-auth-method.yaml`:
```yaml
# expect: secretBackend.kv2.authMethod must be "userpass" or "approle"
secretBackend:
  type: KV2
  kv2:
    authMethod: "AppRole"
    user: "u"
    password: "p"
```

Remaining cases (first line `# expect: <message>` verbatim; values as shown):

| File | `secretBackend.kv2` values | expect message |
|---|---|---|
| `fail-kv2-userpass-missing-user.yaml` | `password: "p"` | `secretBackend.kv2.user or secretBackend.kv2.userSecret is required when authMethod is userpass` |
| `fail-kv2-userpass-missing-password.yaml` | `user: "u"` | `secretBackend.kv2.password or secretBackend.kv2.passwordSecret is required when authMethod is userpass` |
| `fail-kv2-approle-missing-role-id.yaml` | `authMethod: "approle"`, `secretId: "s"` | `secretBackend.kv2.roleId or secretBackend.kv2.roleIdSecret is required when authMethod is approle` |
| `fail-kv2-approle-missing-secret-id.yaml` | `authMethod: "approle"`, `roleId: "r"` | `secretBackend.kv2.secretId or secretBackend.kv2.secretIdSecret is required when authMethod is approle` |
| `fail-kv2-approle-with-userpass-creds.yaml` | `authMethod: "approle"`, `roleId: "r"`, `secretId: "s"`, `user: "u"`, `password: "p"`, `userSecret: "us"`, `passwordSecret: "ps"` | `secretBackend.kv2.user, password, userSecret and passwordSecret cannot be set when authMethod is approle` |
| `fail-kv2-userpass-with-approle-creds.yaml` | `user: "u"`, `password: "p"`, `roleId: "r"`, `secretId: "s"`, `roleIdSecret: "rs"`, `secretIdSecret: "ss"` | `secretBackend.kv2.roleId, secretId, roleIdSecret and secretIdSecret cannot be set when authMethod is userpass` |
| `fail-kv2-userpass-empty-secret-key.yaml` | `user: "u"`, `userSecret: "us"`, `userSecretKey: ""`, `password: "p"` | `secretBackend.kv2.userSecretKey must not be empty when secretBackend.kv2.userSecret is set` |
| `fail-kv2-approle-empty-secret-key.yaml` | `authMethod: "approle"`, `roleId: "r"`, `roleIdSecret: "rs"`, `roleIdSecretKey: ""`, `secretId: "s"` | `secretBackend.kv2.roleIdSecretKey must not be empty when secretBackend.kv2.roleIdSecret is set` |

Each table file has this shape (the `expect` text unquoted after `# expect: `, then):
```yaml
secretBackend:
  type: KV2
  kv2:
    <the values from the table>
```

Do not add fail cases for a missing, `null` or empty `authMethod` (`authMethod: null`, `authMethod: ""`): those are valid and must behave as `userpass`, and are covered as passing secret/catalog cases in Tasks 2 and 3. `fail-kv2-invalid-auth-method.yaml` uses the non-empty value `AppRole`, pinning that a non-empty invalid value still fails.

- [ ] **Step 3: Run the render tests to verify the new cases fail**

Run: `just test-render`
Expected: the nine new `fail-kv2-*` cases print `FAIL fail-kv2-...: rendered, expected an error containing: ...`; all existing cases still print `ok`.

- [ ] **Step 4: Implement the effective method helper, the validation helper, and include it**

Add the effective auth method helper to `charts/lakekeeper/templates/_helpers.tpl`:

```
{{- define "iceberg-catalog.kv2.authMethod" -}}
{{- .Values.secretBackend.kv2.authMethod | default "userpass" -}}
{{- end -}}
```

Sprig's `default "userpass"` treats `nil` (missing key, or the key removed by Helm for a `null` override), `""` and other empty values as empty, returning `"userpass"`; any non-empty value is returned unchanged. The trim markers must leave no whitespace so `include` returns only the method string. This helper is the single source for the effective method: validation, `secret-config-envs.yaml` (Task 2) and `env.base` (Task 3) all call it.

Add the validation helper to `charts/lakekeeper/templates/_validations.tpl` (existing file uses `{{ required "..." nil }}` style):

```
{{- define "iceberg-catalog.validate.kv2" }}
...
{{- end }}
```

It takes `.` (root context), reads `.Values.secretBackend.kv2`, sets `$method := include "iceberg-catalog.kv2.authMethod" .` (so missing/`null`/empty already resolve to `userpass` and never hit the invalid-method error), uses `$method` for all method comparisons, and applies the checks and exact `required` messages in the spec's "Validation rules and messages" table, in that table's order: effective `authMethod` not `userpass` or `approle` (non-empty invalid, e.g. `AppRole` or `foo`); for `approle` mixed userpass settings, missing role ID, missing secret ID, empty `roleIdSecretKey` when `roleIdSecret` set, empty `secretIdSecretKey` when `secretIdSecret` set; for `userpass` mixed AppRole settings, missing user, missing password, empty `userSecretKey` when `userSecret` set, empty `passwordSecretKey` when `passwordSecret` set. Empty-string checks treat an empty inline value and a missing secret name as absent; the default key values alone (`username`, `password`, `role-id`, `secret-id`) must not trigger the mixed or credential checks. Every action line inside the validation helper must start with `{{-` (and the closing `{{- end }}`) so including it produces no output on success.

In `charts/lakekeeper/templates/config/secret-config-envs.yaml`, inside the KV2 branch, immediately after `{{- if eq "kv2" (lower .Values.secretBackend.type) }}` (before `LAKEKEEPER__KV2__URL`), add:

```
  {{- include "iceberg-catalog.validate.kv2" . }}
```

- [ ] **Step 5: Run the render tests to verify all cases pass**

Run: `just test-render`
Expected: every `fail-kv2-*` case prints `ok`, all other cases print `ok` (existing goldens unchanged), exit code 0.

- [ ] **Step 6: Regenerate the chart README**

Run: `just update-readme`
Expected: `charts/lakekeeper/README.md` diff adds rows for `secretBackend.kv2.authMethod`, `authMount`, `roleId`, `roleIdSecret`, `roleIdSecretKey`, `secretId`, `secretIdSecret`, `secretIdSecretKey` and updates the `user`/`password` descriptions from the new comments.

- [ ] **Step 7: Commit Task 1**

```bash
git add charts/lakekeeper/values.yaml charts/lakekeeper/README.md \
  charts/lakekeeper/templates/_helpers.tpl \
  charts/lakekeeper/templates/_validations.tpl \
  charts/lakekeeper/templates/config/secret-config-envs.yaml \
  test/render/cases/fail-kv2-*.yaml
git commit -m "feat: add Vault AppRole values and KV2 credential validation"
```

---

### Task 2: Render auth method, auth mount and inline credentials in the config Secret

**Files:**
- Modify: `charts/lakekeeper/templates/config/secret-config-envs.yaml`
- Modify: `test/render/run.sh`
- Test: `test/render/secret-cases/secret-kv2-userpass.yaml`
- Test: `test/render/secret-cases/secret-kv2-auth-method-empty.yaml`
- Test: `test/render/secret-cases/secret-kv2-auth-method-null.yaml`
- Test: `test/render/secret-cases/secret-kv2-approle-inline.yaml`
- Test: `test/render/secret-cases/secret-kv2-ignored-when-postgres.yaml`
- Test: `test/render/golden/secret-kv2-userpass.yaml` (generated)
- Test: `test/render/golden/secret-kv2-auth-method-empty.yaml` (generated)
- Test: `test/render/golden/secret-kv2-auth-method-null.yaml` (generated)
- Test: `test/render/golden/secret-kv2-approle-inline.yaml` (generated)
- Test: `test/render/golden/secret-kv2-ignored-when-postgres.yaml` (generated)

**Interfaces:**
- Consumes: Task 1 values, `iceberg-catalog.kv2.authMethod` effective-method helper and `iceberg-catalog.validate.kv2` include.
- Produces: rendered config-envs entries `LAKEKEEPER__KV2__AUTH_METHOD` (base64 of the effective method, so missing/empty renders `userpass`), `LAKEKEEPER__KV2__AUTH_MOUNT` (only when `authMount` non-empty), inline `LAKEKEEPER__KV2__USER`/`PASSWORD` only for effective `userpass`, inline `LAKEKEEPER__KV2__ROLE_ID`/`SECRET_ID` only for effective `approle`; `test/render/secret-cases/` harness for config Secret goldens.

- [ ] **Step 1: Add the secret render harness and the five failing secret cases**

Create `test/render/secret-cases/secret-kv2-userpass.yaml`:
```yaml
secretBackend:
  type: KV2
  kv2:
    url: "https://vault.example:8200"
    user: "vault-user"
    password: "vault-password-fixture"
```

Create `test/render/secret-cases/secret-kv2-auth-method-empty.yaml`:
```yaml
secretBackend:
  type: KV2
  kv2:
    url: "https://vault.example:8200"
    authMethod: ""
    user: "vault-user"
    password: "vault-password-fixture"
```

Create `test/render/secret-cases/secret-kv2-auth-method-null.yaml` (Helm removes the `null` override, the same as `--set secretBackend.kv2.authMethod=null`, leaving the key missing):
```yaml
secretBackend:
  type: KV2
  kv2:
    url: "https://vault.example:8200"
    authMethod: null
    user: "vault-user"
    password: "vault-password-fixture"
```

Create `test/render/secret-cases/secret-kv2-approle-inline.yaml`:
```yaml
secretBackend:
  type: KV2
  kv2:
    url: "https://vault.example:8200"
    authMethod: "approle"
    authMount: "custom-approle"
    roleId: "role-id"
    secretId: "secret-id"
```

Create `test/render/secret-cases/secret-kv2-ignored-when-postgres.yaml`:
```yaml
secretBackend:
  type: Postgres
  kv2:
    authMethod: "not-a-method"
    roleIdSecret: "unused"
```

In `test/render/run.sh`:
- Extend the header comment: `secret-cases/<name>.yaml` must render; the output of `templates/config/secret-config-envs.yaml` must equal `golden/<name>.yaml`.
- Add this loop after the `cases/*.yaml` loop and before the workers-off check:

```bash
for f in secret-cases/*.yaml; do
  name=$(basename "$f" .yaml)
  out=$(helm template lk "$CHART" -n lk -f "$f" --show-only templates/config/secret-config-envs.yaml | normalize)
  if [ "${UPDATE:-0}" = 1 ]; then
    echo "$out" >"golden/$name.yaml"; echo "upd  $name"
  elif ! diff -u "golden/$name.yaml" <(echo "$out"); then
    echo "FAIL $name: output differs from golden/$name.yaml (UPDATE=1 to accept)"; failed=1
  else
    echo "ok   $name"
  fi
done
```

- [ ] **Step 2: Run the render tests to verify the secret cases fail**

Run: `just test-render`
Expected: `FAIL secret-kv2-userpass: output differs from golden/secret-kv2-userpass.yaml`, and the same for the four other secret cases (diff reports the golden file is missing); other cases print `ok`.

- [ ] **Step 3: Implement the KV2 rendering in `secret-config-envs.yaml`**

Keep the validation include. At the top of the KV2 branch set `$authMethod := include "iceberg-catalog.kv2.authMethod" .` and use `$authMethod` for every method decision (never the raw `.Values.secretBackend.kv2.authMethod`). Write the KV2 block entries in this order with `| toString | b64enc | quote`:
- `LAKEKEEPER__KV2__URL` (existing, unchanged)
- `LAKEKEEPER__KV2__AUTH_METHOD` from `$authMethod`, always when KV2 is selected (missing/empty input therefore renders `userpass`)
- `LAKEKEEPER__KV2__AUTH_MOUNT` from `.Values.secretBackend.kv2.authMount` only when the value is non-empty
- if `eq $authMethod "userpass"`: `LAKEKEEPER__KV2__USER` when `user` is non-empty and `LAKEKEEPER__KV2__PASSWORD` when `password` is non-empty
- else if `eq $authMethod "approle"`: `LAKEKEEPER__KV2__ROLE_ID` when `roleId` is non-empty and `LAKEKEEPER__KV2__SECRET_ID` when `secretId` is non-empty
- `LAKEKEEPER__KV2__SECRET_MOUNT` (existing, unchanged)

- [ ] **Step 4: Generate the goldens and review them**

Run: `UPDATE=1 just test-render`
Expected: `upd  secret-kv2-userpass`, `upd  secret-kv2-auth-method-empty`, `upd  secret-kv2-auth-method-null`, `upd  secret-kv2-approle-inline`, `upd  secret-kv2-ignored-when-postgres`.

Review the new goldens by decoding the `data` values (e.g. pipe the rendered Secret through `sed`/`base64 -d`, or decode each quoted value with `printf '%s' '<value>' | base64 -D` on macOS / `base64 -d` on GNU) and check:
- `secret-kv2-userpass.yaml`, `secret-kv2-auth-method-empty.yaml` and `secret-kv2-auth-method-null.yaml`: each has `LAKEKEEPER__KV2__URL=https://vault.example:8200`, `LAKEKEEPER__KV2__AUTH_METHOD=userpass`, `LAKEKEEPER__KV2__USER=vault-user`, `LAKEKEEPER__KV2__PASSWORD=vault-password-fixture`, `LAKEKEEPER__KV2__SECRET_MOUNT=kv/data/iceberg`; no `AUTH_MOUNT`, `ROLE_ID`, `SECRET_ID`. The empty and null goldens must match the omitted-authMethod golden's KV2 entries.
- `secret-kv2-approle-inline.yaml`: `URL`, `AUTH_METHOD=approle`, `AUTH_MOUNT=custom-approle`, `ROLE_ID=role-id`, `SECRET_ID=secret-id`, `SECRET_MOUNT=kv/data/iceberg`; no `USER`, `PASSWORD`.
- `secret-kv2-ignored-when-postgres.yaml`: no `LAKEKEEPER__KV2__` key; `LAKEKEEPER__SECRET_BACKEND=Postgres`.

- [ ] **Step 5: Run the render tests to verify they pass**

Run: `just test-render`
Expected: all `secret-kv2-*` cases and all existing cases print `ok`, exit code 0.

- [ ] **Step 6: Commit Task 2**

```bash
git add charts/lakekeeper/templates/config/secret-config-envs.yaml \
  test/render/run.sh test/render/secret-cases/ \
  test/render/golden/secret-kv2-*.yaml
git commit -m "feat: render Vault KV2 auth method, mount and AppRole credentials"
```

---

### Task 3: Secret-reference env entries for AppRole credentials and userpass gating

**Files:**
- Modify: `charts/lakekeeper/templates/_helpers.tpl`
- Test: `test/render/cases/kv2-approle-secret-refs.yaml`
- Test: `test/render/cases/kv2-userpass-secret-refs.yaml`
- Test: `test/render/cases/kv2-auth-method-null-userpass-refs.yaml`
- Test: `test/render/cases/kv2-approle-inline-takes-precedence.yaml`
- Test: `test/render/golden/kv2-approle-secret-refs.yaml` (generated)
- Test: `test/render/golden/kv2-userpass-secret-refs.yaml` (generated)
- Test: `test/render/golden/kv2-auth-method-null-userpass-refs.yaml` (generated)
- Test: `test/render/golden/kv2-approle-inline-takes-precedence.yaml` (generated)

**Interfaces:**
- Consumes: Task 1 values and `iceberg-catalog.kv2.authMethod` effective-method helper; existing `iceberg-catalog.env.base` KV2 block.
- Produces: `LAKEKEEPER__KV2__ROLE_ID` and `LAKEKEEPER__KV2__SECRET_ID` env entries with `valueFrom.secretKeyRef` using `roleIdSecret`/`roleIdSecretKey` and `secretIdSecret`/`secretIdSecretKey` for effective `approle`, only when the inline value is empty and the secret name is set; existing `USER`/`PASSWORD` secretKeyRef entries rendered only for effective `userpass` (including missing/empty `authMethod`).

- [ ] **Step 1: Write the four failing render cases**

Create `test/render/cases/kv2-approle-secret-refs.yaml`:
```yaml
secretBackend:
  type: KV2
  kv2:
    url: "https://vault.example:8200"
    authMethod: "approle"
    roleIdSecret: "vault-role-id"
    secretIdSecret: "vault-secret-id"
```

Create `test/render/cases/kv2-userpass-secret-refs.yaml`:
```yaml
secretBackend:
  type: KV2
  kv2:
    url: "https://vault.example:8200"
    userSecret: "vault-user"
    passwordSecret: "vault-password-fixture"
```

Create `test/render/cases/kv2-auth-method-null-userpass-refs.yaml` (Helm removes the `null` override, so the effective method falls back to `userpass`):
```yaml
secretBackend:
  type: KV2
  kv2:
    url: "https://vault.example:8200"
    authMethod: null
    userSecret: "vault-user"
    passwordSecret: "vault-password-fixture"
```

Create `test/render/cases/kv2-approle-inline-takes-precedence.yaml`:
```yaml
secretBackend:
  type: KV2
  kv2:
    url: "https://vault.example:8200"
    authMethod: "approle"
    roleId: "inline-role-id"
    roleIdSecret: "unused-role-secret"
    secretId: "inline-secret-id"
```

- [ ] **Step 2: Run the render tests to verify the new cases fail**

Run: `just test-render`
Expected: `FAIL kv2-approle-secret-refs: output differs from golden/kv2-approle-secret-refs.yaml` and the same for the other three (golden files missing); all existing cases print `ok`.

- [ ] **Step 3: Update the KV2 block of `iceberg-catalog.env.base` in `_helpers.tpl`**

Inside `{{- if eq "kv2" (lower .Values.secretBackend.type) }}`, set `$authMethod := include "iceberg-catalog.kv2.authMethod" .` (same effective method helper as validation and the config Secret), wrap the existing `USER` and `PASSWORD` entries in `{{- if eq $authMethod "userpass" }}` (keep their existing `empty` inline + secret-name conditions unchanged), and add an `{{- else if eq $authMethod "approle" }}` branch with:
- `- name: LAKEKEEPER__KV2__ROLE_ID` with `valueFrom.secretKeyRef` `name: {{ .Values.secretBackend.kv2.roleIdSecret }}`, `key: {{ .Values.secretBackend.kv2.roleIdSecretKey }}`, only when `empty .Values.secretBackend.kv2.roleId` and `roleIdSecret` is set;
- `- name: LAKEKEEPER__KV2__SECRET_ID` with the same pattern for `secretId`/`secretIdSecret`/`secretIdSecretKey`.

Keep the existing indentation/trim markers of the surrounding block.

- [ ] **Step 4: Generate the goldens and review them**

Run: `UPDATE=1 just test-render`
Expected: `upd  kv2-approle-secret-refs`, `upd  kv2-userpass-secret-refs`, `upd  kv2-auth-method-null-userpass-refs`, `upd  kv2-approle-inline-takes-precedence`.

Review the `catalog-deployment.yaml` env section in each golden:
- `kv2-approle-secret-refs.yaml`: contains `LAKEKEEPER__KV2__ROLE_ID` -> `secretKeyRef: { name: vault-role-id, key: role-id }` and `LAKEKEEPER__KV2__SECRET_ID` -> `secretKeyRef: { name: vault-secret-id, key: secret-id }`; no `LAKEKEEPER__KV2__USER` or `LAKEKEEPER__KV2__PASSWORD` entries.
- `kv2-userpass-secret-refs.yaml` and `kv2-auth-method-null-userpass-refs.yaml`: contain `LAKEKEEPER__KV2__USER` -> `{ name: vault-user, key: username }` and `LAKEKEEPER__KV2__PASSWORD` -> `{ name: vault-password-fixture, key: password }`; no `ROLE_ID` or `SECRET_ID` entries. The null-authMethod golden has the same KV2 env entries as the userpass golden.
- `kv2-approle-inline-takes-precedence.yaml`: contains no `LAKEKEEPER__KV2__ROLE_ID` or `LAKEKEEPER__KV2__SECRET_ID` entries (inline values stay in the config-envs Secret).

No existing golden should change (existing cases use the default `userpass` method or Postgres).

- [ ] **Step 5: Run the render tests to verify they pass**

Run: `just test-render`
Expected: all cases print `ok`, exit code 0.

- [ ] **Step 6: Commit Task 3**

```bash
git add charts/lakekeeper/templates/_helpers.tpl \
  test/render/cases/kv2-*.yaml \
  test/render/golden/kv2-*.yaml
git commit -m "feat: pass Vault AppRole secret references to Lakekeeper pods"
```

---

### Task 4: CI step compatibility and changelog entry

**Files:**
- Modify: `.github/workflows/lint-and-test.yaml`
- Modify: `charts/lakekeeper/Changelog.md`

**Interfaces:**
- Consumes: Task 2 rendered KV2 validation/env contract.
- Produces: CI's existing KV2 secret-mount render step passes with the new validation; changelog documents the chart feature.

- [ ] **Step 1: Give the CI KV2 render step userpass credentials**

In `.github/workflows/lint-and-test.yaml`, step `Test KV2 secret mount rendering`, add the two credential sets to the `helm template` command (validation now requires them for `secretBackend.type=KV2`):

```yaml
          helm template issue-1918 charts/lakekeeper \
            --show-only templates/config/secret-config-envs.yaml \
            --set secretBackend.type=KV2 \
            --set secretBackend.kv2.user=user \
            --set secretBackend.kv2.password=vault-password-fixture \
            --set-string secretBackend.kv2.secretMount="$secret_mount" \
            | grep -F "LAKEKEEPER__KV2__SECRET_MOUNT: \"$encoded_secret_mount\""
```

Verify the command locally:
```bash
helm dependency build charts/lakekeeper
secret_mount='my/custom/kv/path'
encoded_secret_mount=$(printf '%s' "$secret_mount" | base64 | tr -d '\n')
helm template issue-1918 charts/lakekeeper \
  --show-only templates/config/secret-config-envs.yaml \
  --set secretBackend.type=KV2 \
  --set secretBackend.kv2.user=user \
  --set secretBackend.kv2.password=vault-password-fixture \
  --set-string secretBackend.kv2.secretMount="$secret_mount" \
  | grep -F "LAKEKEEPER__KV2__SECRET_MOUNT: \"$encoded_secret_mount\""
```
Expected: the `grep` matches and prints the `LAKEKEEPER__KV2__SECRET_MOUNT` line; exit code 0.

- [ ] **Step 2: Add the changelog entry**

Insert under `## [Unreleased]` -> `### Added` in `charts/lakekeeper/Changelog.md`:

```markdown
* `secretBackend.kv2`: authenticate to Vault KV2 with AppRole: set `secretBackend.kv2.authMethod: approle` with `roleId` or `roleIdSecret`, `secretId` or `secretIdSecret`, and optionally `authMount`. The chart renders `LAKEKEEPER__KV2__AUTH_METHOD`, `LAKEKEEPER__KV2__AUTH_MOUNT`, `LAKEKEEPER__KV2__ROLE_ID` and `LAKEKEEPER__KV2__SECRET_ID`, and fails the render when a non-empty `authMethod` is not `userpass` or `approle`, when credentials of the selected method are missing, when credentials of the other method are set, or when a secret name is set with an empty secret key. A missing or empty `authMethod` is treated as `userpass`, so `--reuse-values` upgrades keep working. Requires a Lakekeeper version with AppRole support for the KV2 secret backend.
```

- [ ] **Step 3: Final verification**

Run:
```bash
just test-render
just update-readme
git diff --exit-code charts/lakekeeper/README.md
```
Expected: `just test-render` prints `ok` for every case and exits 0; `just update-readme` leaves `README.md` unchanged (`git diff --exit-code` exits 0).

- [ ] **Step 4: Commit Task 4**

```bash
git add .github/workflows/lint-and-test.yaml charts/lakekeeper/Changelog.md
git commit -m "ci: keep KV2 render step valid and document AppRole support"
```

---

## Completion checklist

- [ ] `just test-render` passes with all fail cases, secret cases and catalog cases, including missing/`null`/empty `authMethod` behaving as `userpass` and non-empty invalid `authMethod` failing.
- [ ] `just update-readme` produces no further diff.
- [ ] `charts/lakekeeper/Chart.yaml` and default image tags in `_helpers.tpl` are unchanged.
- [ ] Only chart/CI/docs/changelog files from Tasks 1-4 are in the commits; no version bump.
