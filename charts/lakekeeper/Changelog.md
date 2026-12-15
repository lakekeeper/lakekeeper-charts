# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
* By default, the catalog, db-migration and worker Pods use the `RuntimeDefault` seccomp profile, and their Lakekeeper containers and the OPA sidecar run with `allowPrivilegeEscalation: false`, `runAsNonRoot: true` and `capabilities.drop: [ALL]`. To turn off one of these settings in `catalog.podSecurityContext` or `catalog.containerSecurityContext`, set it to `null` in your values, for example `catalog.containerSecurityContext.runAsNonRoot: null`. After `helm upgrade --reuse-values` from an older chart, use `--reset-then-reuse-values` to get these defaults.

### Added
* `catalog.livenessProbe.type` (`tcpSocket` or `httpGet`), `catalog.livenessProbe.path` and `catalog.readinessProbe.path` choose what the catalog and worker probes call. Set them to `/health/live` and `/health/ready` once the Lakekeeper image provides those endpoints ([lakekeeper#2394](https://github.com/lakekeeper/lakekeeper/issues/2394)). Task and optimize worker Pods use `catalog.readinessProbe.path` for their readiness probe. Values that an older release does not have (for example after `helm upgrade --reuse-values`) fall back to `tcpSocket` for the liveness type and `/health` for the paths.

### Fixed
* Catalog Pods no longer restart during a database outage ([#170](https://github.com/lakekeeper/lakekeeper-charts/issues/170)). The default liveness probe (`catalog.livenessProbe.type: tcpSocket`) only checks that the process accepts TCP connections on port 8181 instead of calling `/health`, which fails while any dependency is down. The readiness probe still calls `/health`, so the Pod stays unready until its dependencies recover.

## [0.16.0] - 2026-12-08

### Changed
* Update OPA to v1.23.0, the OpenFGA Chart to v0.4.3 (OpenFGA v1.23.0) and the Postgres Chart to v1.6.10 (Postgres 19.0).
  * ⚠️ Major Postgres version bump (18 -> 19). There is **no automatic data migration**: PostgreSQL 19 does not start on a data directory created by PostgreSQL 18 without a manual `pg_upgrade`. To keep PostgreSQL 18, set `postgresql.image.tag: "18.7"`. The embedded Postgres is intended for testing only — use an external Postgres for production.

### Added
* `taskWorkers`: run background tasks, such as snapshot expiration and orphan file removal, in their own worker Pods with their own CPU and memory, so that the catalog Pods are sized for the API alone. Set `taskWorkers.groups.snapshots-and-orphans.mode` to `standing` (always running) or `keda` (started when tasks wait). The default `catalog` changes nothing. After `helm upgrade --reuse-values` from an older chart, use `--reset-then-reuse-values` to turn task workers on.

### Fixed
* `optimizeWorkers.enabled` also refuses a `LAKEKEEPER__TASK_OPTIMIZE_WORKERS` entry in `catalog.extraEnv` that uses `valueFrom`. Before, the catalog Pods could run optimize tasks next to the API.
* `optimizeWorkers` reads a number with a leading zero as a decimal number, such as `drainTimeout: 0300s` or `memory: 016Gi`. Before, the chart read it as an octal number: it checked a shorter drain time and gave the workers less memory.
* `optimizeWorkers.sizeClasses` refuses a `resources.memory` of 0. Before, the chart rendered it as `0Ei`.

## [0.15.0] - 2026-11-18

### Added
* `optimizeWorkers.mode` (default `keda`): with `mode: standing`, the chart runs optimize workers as one Deployment per size class with `standing.replicas` workers that always run, so tasks start at once and KEDA is not needed. The default class has `standing.replicas: 1`. Standing workers use `strategy: Recreate`, a readiness probe on `/health`, and `cluster-autoscaler.kubernetes.io/safe-to-evict: "true"` (a value in `optimizeWorkers.podAnnotations` wins). Values of chart 0.14 keep running KEDA workers, also with `helm upgrade --reuse-values`.

### Fixed
* `env` values that end with a newline reach the Pods unchanged: the last `env` entry of optimize workers keeps its final newline (for example a PEM certificate in `optimizeWorkers.extraEnv`), and the last `catalog.extraEnv` value of the catalog gets no extra newline.

## [0.14.1] - 2026-11-17

### Changed
* Default to Lakekeeper Community v0.15.1, Plus v0.15.1. See the [release notes](https://docs.lakekeeper.io/about/release-notes/) and [Plus release notes](https://docs.lakekeeper.io/about/enterprise-release-notes/).
* Update OPA to v1.22.4 and the Postgres Chart to v1.6.9 (Postgres 18.7).

## [0.14.0] - 2026-11-07

### Changed
* Default to Lakekeeper Community v0.15.0, Plus v0.15.0, and update the OPA bridge policies to Lakekeeper 0.15. The policies need Lakekeeper 0.15 or later. With an older `catalog.image.tag`, Trino `CREATE VIEW` is denied, and so is a query on another user's DEFINER view that reads another view. Read the breaking changes and upgrade notes in the [release notes](https://docs.lakekeeper.io/about/release-notes/) and, for Plus, the [Plus release notes](https://docs.lakekeeper.io/about/enterprise-release-notes/) before you upgrade.
* Update OPA to v1.22.2 and the OpenFGA Chart to v0.4.1 (OpenFGA v1.22.1).
* CI: Update chart-releaser-action to v1.9.0 and kind-action to v1.15.2. The release job skips a chart version that is already released.

### Added
* `optimizeWorkers` for Lakekeeper Plus 0.15 or later: with `optimizeWorkers.enabled: true` (default `false`), the chart creates one KEDA ScaledJob per entry of `optimizeWorkers.sizeClasses` and a ClusterIP Service `<fullname>-metrics` that KEDA reads the demand of each size class from. Each Job runs one optimize worker with the CPU and memory of its class. The chart sets `LAKEKEEPER__OPTIMIZE__AVAILABLE=true` and the size classes on the catalog Pods and the Jobs. Requires KEDA in the cluster. See [Optimize Workers](https://docs.lakekeeper.io/docs/latest/optimize-workers/).

### Fixed
* `catalog.terminationPeriod` was ignored. The catalog Pods now get it as `terminationGracePeriodSeconds` (default 60 seconds; before, Kubernetes used its default of 30 seconds).
* Fix invalid Deployment YAML when `OPABridge.lakekeeper.existingSecret` is set

## [0.13.0] - 2026-10-25

### ⚠️ Upgrade notes
* The Lakekeeper 0.14 migration rewrites table and view schemas and can take several minutes. Reads keep working apart from a short pause at the end; changes wait until it is done. Back up the database first (no downgrade to 0.13) and raise `helm upgrade --timeout`. See "Upgrading to Chart 0.13" in the [README](./README.md).

### Changed
* Default to Lakekeeper Community v0.14.2, Plus v0.14.2. See the [release notes](https://docs.lakekeeper.io/about/release-notes/). Breaking:
  * Invalid OpenID settings stop startup: an empty or multi-word `LAKEKEEPER__OPENID_SCOPE`, unknown keys under `LAKEKEEPER__OPENID_PROVIDERS__<IDP_ID>__`, or `auth.k8s.enabled` without `auth.k8s.audience` when a provider checks scopes or claims.
  * Rename `LAKEKEEPER__TASK_TABULAR_EXPIRATION_WORKERS` to `LAKEKEEPER__TASK_SOFT_DELETION_WORKERS`.
  * Remove `LAKEKEEPER__OPENFGA__AUTHORIZATION_MODEL_VERSION` if set; otherwise the OpenFGA model update is skipped and Lakekeeper does not start.
  * New audit log format; update your parsers. (see Lakekeeper release notes)
  * `LAKEKEEPER__MAX_REQUEST_BODY_SIZE` defaults to 32 MiB (was 2 MiB). `LAKEKEEPER__CACHE__ROLE_MEMBERS__*` has no effect (cache was removed).
* Update OPA bridge policies to Lakekeeper 0.14 (required for cross-schema renames).
  * Reading a view in Trino now requires `select` instead of `get_metadata`.
  * `OPABridge.opaConfig` now evicts expired entries from OPA's response cache every 60s (OPA keeps them forever by default).
* Update OPA to v1.21.4, OpenFGA Chart to v0.3.16 (OpenFGA v1.22.0), Postgres Chart to v1.6.8 (Postgres 18.6)
* CI: Update Helm to v3.22.1, chart-testing to v3.15.0, chart-testing-action to v2.9.0, kind-action to v1.15.1, Python to 3.15

### Added
* `catalog.strategy` for the catalog Deployment (default unchanged)

### Fixed
* `secretBackend.kv2.secretMount` was ignored and rendered as `<nil>`
* Changelog link in the README

## [0.12.0] - 2026-08-29

### Changed
* Default to Lakekeeper Community v0.13.3, Enterprise v0.13.5
  * ⚠️ Lakekeeper 0.13 changes the default storage layout for **newly created** namespaces to `<base>/<tabular-uuid>` and refuses to start against a database that was migrated by a newer version (no downgrades). See the [Lakekeeper v0.13.0 release notes](https://github.com/lakekeeper/lakekeeper/releases/tag/v0.13.0).
* Update OPA docker tag to v1.18.1
* Update OpenFGA Chart to v0.3.10 / OpenFGA v1.18.1
* Update Postgres Chart to v1.6.4, Postgres 18.4
  * ⚠️ Major Postgres version bump (17 -> 18). There is **no automatic data migration**: PostgreSQL 18 will not start on a data directory created by PostgreSQL 17 without a manual `pg_upgrade`. The embedded Postgres is intended for testing only — use an external Postgres for production.

### Added
* Add `catalog.dbMigrations.ttlSecondsAfterFinished` to automatically delete finished db-migration Jobs

## [0.11.0] - 2026-05-11

### Changed
* Update OPA docker tag to v1.16.1

### Added
* Render `catalog.extraEnv`, `catalog.extraEnvFrom`, `OPABridge.extraEnv` and `OPABridge.extraEnvFrom` through `tpl` so values can reference other chart values / templates

### Fixed

## [0.10.1] - 2026-04-05

### Fixed
* Fix OPA Bridge sidecar failing to start with OPA >= 1.13 due to read-only root filesystem in Chainguard base image
* Fix internal OpenFGA endpoint DNS resolution on clusters with custom DNS search domains (use absolute FQDN)

### Changed
* Move OPA config mount from `/run/secrets` to `/etc/opa` to avoid conflict with `/var/run` symlink

## [0.10.0] - 2026-04-05

### Changed
* Default to Lakekeeper Community v0.12.0, Enterprise v0.11.3
* Update OPA bridge policies to Lakekeeper 0.12 with batch check
* Update OPA docker tag to v1.15.1
* Update OpenFGA Chart to v0.2.62 / OpenFGA v1.14.0
* Update Postgres Chart to v1.5.13, Postgres 17.9
* Remove trailing whitespace from .rego files to improve k8s formatting

### Added
* Add support for `CreateViewWithSelectFromColumns` operation in OPA bridge (requires table read permissions)
* Allow Superset access to system tables to create new datasets
* Add Service Port for Prometheus Metrics
* Add support for Trino ADD_FILES function
* Add explicit `namespace` to all namespace-scoped resource templates (#120)

### Fixed

## [0.9.0] - 2026-01-02

### Changed
* Default to Lakekeeper Community v0.11.1, Plus v0.11.0
* Update OpenFGA Chart to v0.2.50 / OpenFGA 1.11.2
* Update Postgres Chart to v1.5.12, Postgres 17.7

### Added
* Add support for Lakekeeper's OPA bridge via `OPABridge` configuraiton options
* Add support for "cedar" Authorizer - extend RBAC permissions to `get configmaps` in Namespace

### Fixed

## [0.8.1] - 2025-11-03

### Added
* Add option to fetch OpenFGA Client Credentials from Kubernetes Secret

### Fixed
* Update Lakekeeper to v0.10.4
* Unpin openfga image version to avoid the image version drifting from the helm chart version
* Fix default `extraEnvVars` indentation in OpenFGA subchart to enable cache

## [0.8.0] - 2025-10-09

### Changed
* Migrate from bitnami postgresql chart to groundhog2k (No migration provided)
* Update Lakekeeper to v0.10.2
* Update OpenFGA to v1.10.2 / Chart to v0.2.44
* Enable OpenFGA Caching by default
* Disable OpenFGA Playground by default
* Change `ICEBERG_REST__` config prefix to `LAKEKEEPER__` for all environment variables (Lakekeeper still supports the old prefix for backwards compatibility)

### Added
* Add support for setting `priorityClassName` for Lakekeeper Catalog Pods
* Expose Metrics Port 9000 for Catalog Pods
* Add boolean `catalog.prometheus.setScrapeAnnotations` configuration option to set prometheus scrape labels
* Option to use Lakekeeper Plus image (requires license)

### Fixed

## [0.7.1] - 2025-08-15

### Changed
* Update Lakekeeper to v0.9.5
* Update Postgres Chart to 16.7.26
* Switch to Lakekeeper copies of bitnami images for postgressql to avoid breaking deployments when bitnami removes all tags but the `latest` as part of their [Secure Image initiative](https://news.broadcom.com/app-dev/broadcom-introduces-bitnami-secure-images-for-production-ready-containerized-applications). Check the README for more information.

### Added
* Expose Metrics Port 9000 for Catalog Pods
* Add boolean `catalog.prometheus.setScrapeAnnotations` configuration option to set prometheus scrape labels

## [0.7.0] - 2025-07-03

### Changed
* Update Lakekeeper to v0.9.2
* Change order of initContainers: `extraInitContainers` now precede the DB-Check
* Update OpenFGA Chart to v0.2.35 / Application to v1.8.16
* Update Postgres to 16.7.15

### Added
* Add option to set Kubernetes Authentication Audience

### Fixed
* Correctly mount "extraContainers" in the 

## [0.6.0] - 2025-05-09

### Fixed
* Volume mounting in the database migration job pod
* Downgrade OpenFGA to 0.8.6 due to a [knwon bug](https://github.com/lakekeeper/lakekeeper/issues/1068) in Version 0.8.11

### Changed
* Upgrade Lakekeeper to Version 0.8.5, better support for Postgres 17, fix `x-forwarded-host` header usage
* `BASE_URI` is no longer added per default. Lakekeeper now uses the HOST header as well as `x-forwarded-xxx` headers


## [0.5.4] - 2025-05-05

### Fixed
* Missing Volume mount in the database migration job pod

### Changed

## [0.5.3] - 2025-05-03

### Fixed
* Corrected Helm templates to use `.Values.catalog.extraEnvFrom` instead of the incorrect `.Values.catalog.envFrom` to match the `values.yaml`

### Changed
* Update Lakekeeper to Version 0.8.4
* Update OpenFGA dependency to Chart Version 0.2.29, OpenFGA v1.8.11
* Update Postgres dependency to Chart Version 16.6.6

## [0.5.2] - 2025-04-18

### Changed
* Update Lakekeeper to Version 0.8.3 (fixes UI issue where setting permissions doesn't work)

## [0.5.1] - 2025-04-17

### Changed
* Update Lakekeeper to Version 0.8.2
* Add `auth.k8s.legacyEnabled` configuration value

### Fixed
* Changes to db-migration.yaml Job spec:
  * Reference `.Values.catalog.dbMigrations.resources` instead of `.Values.catalog.resources`
  * Reference `.Values.catalog.dbMigrations.podAnnotations` instead of `.Values.catalog.podAnnotations`
* Use `LAKEKEEPER` prefix for openid configuration options

## [0.5.0] - 2025-04-08

### Changed
* Change default of `openfga.datastore.migrationType` to `initContainer` so openfga migrations are run in an init container when `internalOpenFGA` is `true`. [Relevant openfga PR/Issue](https://github.com/openfga/helm-charts/pull/157). Thanks @eklesel!
* Update Lakekeeper to Version 0.8.0
* Update OpenFGA to Chart 0.2.26, Version v1.8.9
* Upgrade PostgreSQL Chart to 16.6.2

## [0.4.3] - 2025-03-04

### Migrating from 0.3.0: 
Please check notes for 0.4.1

### Changed
* Update Lakekeeper to Version `0.7.4`

## [0.4.3] - 2025-03-04

### Migrating from 0.3.0: 
Please check notes for 0.4.1

### Changed
* Update Lakekeeper to Version `0.7.3`

## [0.4.2] - 2025-02-28

### Migrating from 0.3.0: 
Please check notes for 0.4.1

### Changed
* Update Lakekeeper to Version `0.7.2`

## [0.4.1] - 2025-02-26

### Migrating from 0.3.0: 

As we changed the pod-selectors of Lakekeeper's deployment according to Kubernetes [Recommended Labels](https://kubernetes.io/docs/concepts/overview/working-with-objects/common-labels/) (thanks @nlamirault), the deployment needs to be synced using the `--force` option.

### Changed
* Update Lakekeeper to Version `0.7.1`
* Improve values.yaml descriptions regarding PG encryption key
* Prevent postgres encryption secret being created if a secret is specified
* Better ArgoCD compatibility via Annotations for OpenFGA & DB migrate job to avoid deadlocks.
* Disable `helmWait` by default.
* Add hook annotations to DB migration independent of `helmWait` value. (except `helm-hook-enabled: false`)
* Update openfga sub-chart to `0.2.23`
* Update postgres sub-chart to `16.4.14`
* Support all Kubernetes recommended labels

## [0.4.0] - 2025-02-26
Non existant

## [0.3.2] - 2025-01-27

### Changed
* Update Lakekeeper to Version `0.6.2`

## [0.3.1] - 2025-01-27

### Changed
* Update Lakekeeper to Version `0.6.1`
* Update PostgreSQL to `16.4.5`
* Update OpenFGA to `0.2.21`

## [0.3.0] - 2025-01-17

### Changed
* Update Lakekeeper to Version `0.6.0`
* Update PostgreSQL to `16.4.3`


## [0.2.1] - 2024-12-17

### Added
* Update Lakekeeper to Version `0.5.2`

### Fixed
* Deployment under root-path "/" with built-in ingress
* `externalDatabase.userSecret` was not beeing used
* `auth.oauth2.ui.scopes` had no effect

### Changed


## [0.2.0] - 2024-12-09

### Added
* `audience`, `additionalIssuers` and `ui` for `auth.oauth2`
* Kubernetes Authentication (`auth.k8s`) including a ClusterRoleBinding to validate tokens
* Authorization configuration `authz`
* Dependency on OpenFGA HelmChart if `internalOpenFGA` is true
* Bootstrapping Test

### Fixed

### Changed
* Upgrade Lakekeeper to Version `0.5.1`
* Upgrade Postgres dependency to `16.2.5`
* Renamed `auth.oauth2.client_id` to `auth.oauth2.audience`
* Renamed `auth.oauth2.provider_uri` to `auth.oauth2.providerUri`


## [0.1.5] - 2024-11-13

### Fixed
* `extraEnv` are added twice
* Bump Lakekeeper to Version 0.4.3 - Fixes a bug where remote signing is not working with AWS S3


## [0.1.4] - 2024-10-28

### Fixed
Bump Lakekeeper to Version 0.4.2 - Azure performance improvements & Support for self-signed S3 certificates

## [0.1.3] - 2024-10-23

### Fixed
Fixed `extraVolumeMounts` not attached to migrate job

## [0.1.2] - 2024-10-15

### Changed
Bump Lakekeeper to Version 0.4.1 - GCP fixes

## [0.1.0] - 2024-10-04

Initial Release with Version 0.4.0 migrated from the tip-catalog charts!
