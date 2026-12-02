# Official Lakekeeper Helm-Chart
Helm Chart for Lakekeeper - a rust native Iceberg Rest Catalog

[![Artifact Hub](https://img.shields.io/endpoint?url=https://artifacthub.io/badge/repository/lakekeeper&color=3f6ec6&labelColor=&logoColor=white)](https://artifacthub.io/packages/helm/lakekeeper/lakekeeper)
![Version: 0.15.0](https://img.shields.io/badge/Version-0.15.0-informational?style=flat-square) ![Type: application](https://img.shields.io/badge/Type-application-informational?style=flat-square) ![AppVersion: 0.15.1](https://img.shields.io/badge/AppVersion-0.15.1-informational?style=flat-square)

Please check our [Documentation](http://docs.lakekeeper.io), the [Lakekeeper Repository](https://github.com/lakekeeper/lakekeeper) and the [`values.yaml`](https://github.com/lakekeeper/lakekeeper-charts/blob/main/charts/lakekeeper/values.yaml) for more information.

## ⚠️ Important Notice: Migration from Bitnami to groundhog2k

This Chart used to rely on the Bitnami PostgreSQL Helm chart for postgres for both Lakekeeper and OpenFGA. Due to the [Bitnami Secure Images initiative](https://news.broadcom.com/app-dev/broadcom-introduces-bitnami-secure-images-for-production-ready-containerized-applications), this was no longer possible. We now moved to [`groundhog2k/posgres`](https://github.com/groundhog2k/helm-charts) with Chart Version `0.8.0`.

**Changes:**
- Version `0.7.1`: Transition from Bitnami images to self-hosted images on Quay.io to ensure deployment stability
- Version `0.8.0`: Migration to [`groundhog2k/posgres`](https://github.com/groundhog2k/helm-charts).

**Important notes:**
- No automatic migration will be provided by this chart
- **Back up your database before updating to prevent data loss**
- As noted in the installation section and [Production Checklist](https://docs.lakekeeper.io/docs/nightly/production/), the databases included with this chart are **not production-ready**

## Installing the Chart

To install the chart with the release name `my-release`:

```bash
helm repo add lakekeeper https://lakekeeper.github.io/lakekeeper-charts/
helm install my-lakekeeper lakekeeper/lakekeeper
```

⚠️ This chart by default deploys the "postgresql" subchart. This setup is not production ready. For production deployments, please deploy an external database, set `postgresql.enabled` to false and use the `externalDatabase.*` parameters to configure the connection. To deploy production ready Databases on Kubernetes, we recommend to use the [`CloudNativePGOperator`](https://cloudnative-pg.io/).

For potential additional steps that are required for upgrades, please check the [Changelog](./Changelog.md)

## ⚠️ Upgrading to Chart 0.13 (Lakekeeper 0.14)

The 0.14 migration rewrites table and view schemas and can take several minutes on large catalogs. Reads keep working: the 0.13 pods serve them until the migration is done, apart from a short pause at its end. Changes wait until then.

1. **Back up the database.** There is no downgrade to 0.13 without restoring it.
2. **Check for tables and views that would share a location.** This query must return no rows (see the [release notes](https://docs.lakekeeper.io/about/release-notes/) to fix them):
   ```sql
   SELECT warehouse_id, rtrim(fs_location, '/'), array_agg(tabular_id || ' ' || typ || ' ' || array_to_string(tabular_namespace_name, '.') || '.' || name || CASE WHEN deleted_at IS NOT NULL THEN ' (dropped)' ELSE '' END) FROM tabular GROUP BY 1, 2 HAVING count(*) > 1 AND count(DISTINCT fs_location) > 1;
   ```
3. **Check your configuration** against the breaking changes in the [Changelog](./Changelog.md).
4. **Upgrade** with a timeout that covers the migration:
   ```bash
   helm upgrade my-lakekeeper lakekeeper/lakekeeper --version 0.13.0 -f my-values.yaml --timeout 30m
   ```

**Optional: read-only mode.** To reject changes with `503` instead of letting them wait, switch the running 0.13 release to read-only first, then upgrade without the setting:
```bash
helm upgrade my-lakekeeper lakekeeper/lakekeeper --version 0.12.0 -f my-values.yaml \
  --set catalog.config.LAKEKEEPER__MAINTENANCE_MODE=read-only
kubectl rollout status deployment/my-lakekeeper
helm upgrade my-lakekeeper lakekeeper/lakekeeper --version 0.13.0 -f my-values.yaml --timeout 30m
```
In 0.13, read-only mode also rejects S3 remote signing and Trino (OPA bridge) requests. With Lakekeeper Plus, also set `LAKEKEEPER__TASK_EXPIRE_SNAPSHOTS_WORKERS` and `LAKEKEEPER__TASK_REMOVE_ORPHAN_FILES_WORKERS` to `0`.

To stop all 0.13 pods during the migration instead, upgrade with `--set catalog.strategy.type=Recreate`.

## Optimize Workers (Lakekeeper Plus)

With Lakekeeper Plus 0.15 or later, the chart can run [optimize](https://docs.lakekeeper.io/docs/latest/optimize/) workers. `optimizeWorkers.mode` chooses how they run:

- `keda` (default): [KEDA](https://keda.sh/) starts workers as Kubernetes Jobs only while optimize tasks wait. Nodes are free while there is nothing to do. Install KEDA in the cluster first.
- `standing`: a Deployment per size class keeps workers running all the time, so tasks start at once. No KEDA needed.

```yaml
lakekeeper:
  edition: plus
optimizeWorkers:
  enabled: true
  mode: keda # or standing
```

The chart creates one ScaledJob or Deployment per entry of `optimizeWorkers.sizeClasses`. The default is one class `small` with 2 CPUs and 8 GiB memory, with at most 2 Jobs (`keda.maxJobs`) or 1 standing worker (`standing.replicas`). The chart's `values.yaml` lists larger classes as comments. If your nodes have room for them, copy them into your `optimizeWorkers.sizeClasses` and keep `small`. By default, each worker requests 4 GiB of node disk per CPU for spilling (`optimizeWorkers.spill`). If your nodes have small disks, set `optimizeWorkers.spill.type: pvc`. With `optimizeWorkers.enabled: true`, the chart also sets `LAKEKEEPER__OPTIMIZE__AVAILABLE=true` on the catalog Pods and the workers. To choose the size classes and the other `optimizeWorkers.*` values, see [Optimize Workers](https://docs.lakekeeper.io/docs/latest/optimize-workers/).

Optimize itself is off by default. Turn it on for each warehouse that should use it, see [Turn It On](https://docs.lakekeeper.io/docs/latest/optimize/#turn-it-on).

With `keda`, KEDA reads the demand of each size class from port 9000 of the catalog Pods, through the Service `<fullname>-metrics`. If NetworkPolicies restrict traffic to the catalog Pods, allow the KEDA operator to reach this port.

Standing workers restart with each new chart version and each change of the catalog configuration or the worker Pods, not when only `standing.replicas` changes. A running task stops and continues on a new worker.

Turning the workers off, switching the mode, renaming or removing a class, or uninstalling the chart deletes the ScaledJob or Deployment of the class, and Kubernetes stops its running workers with it.

Each worker opens up to 2 read and 2 write connections to Postgres (`optimizeWorkers.databasePoolConnections`). Make sure Postgres allows 4 more connections for every worker that can run at the same time (`keda.maxJobs` or `standing.replicas` of each class).

With Helm 4 and `keda`, write CPU, memory and size values that reach the worker Jobs (`catalog.extraVolumes`, `optimizeWorkers.extraInitContainers`, `optimizeWorkers.extraVolumes`) as Kubernetes writes them, and quote numbers: `"1"`, `500m`, `1Gi`, not `1`, `1000m` or `1024Mi`. KEDA rewrites other forms, and the next `helm upgrade` fails with a conflict.

Lakekeeper can also run optimize in the catalog Pods (`LAKEKEEPER__TASK_OPTIMIZE_WORKERS`), but we do not recommend it: compaction needs a lot of memory and CPU, which the API then lacks.

## Task Workers

By default, the catalog Pods run Lakekeeper's background tasks next to the API. Some tasks can need a lot of memory, for example snapshot expiration and orphan file removal of large tables in Lakekeeper Plus. If they make the catalog Pods run out of memory and restart, run them in their own worker Pods with `taskWorkers`. Most installations do not need this. Optimize has its own workers, see [Optimize Workers](#optimize-workers-lakekeeper-plus).

The chart ships the group `snapshots-and-orphans`, with the queues `expire_snapshots` and `remove_orphan_files`. To move it to worker Pods, set its `mode`:

```yaml
lakekeeper:
  edition: plus
taskWorkers:
  groups:
    snapshots-and-orphans:
      mode: standing # or keda
```

`mode` says where the tasks of a group run:

- `catalog` (default): in the catalog Pods, as without `taskWorkers`. The chart creates nothing for the group.
- `keda`: [KEDA](https://keda.sh/) starts worker Pods as Kubernetes Jobs only while tasks wait or run, at most `keda.maxJobs` (2) at the same time. A Pod stops when none of its queues had a task for 3 minutes (`taskWorkers.keda.idleExitAfter`). While a KEDA worker Pod runs, Karpenter and the cluster autoscaler keep its node, so for a group that has tasks all the time, `standing` fits better. Install KEDA in the cluster first.
- `standing`: a Deployment keeps `standing.replicas` (1) worker Pods running all the time. No KEDA needed.

With `keda` or `standing`, the chart sets the worker counts of the group's queues to 0 on the catalog Pods, so the catalog Pods restart once.

With `keda`, KEDA reads the demand of each queue from port 9000 of the catalog Pods, through the Service `<fullname>-metrics`. If NetworkPolicies restrict traffic to the catalog Pods, allow the KEDA operator to reach this port. With Helm 4, write the values that reach the worker Jobs (`catalog.extraVolumes`, `taskWorkers.extraInitContainers`, `taskWorkers.extraVolumes`) as Kubernetes writes them, as described for optimize workers. The chart writes the `resources` of each group in this form for you.

Standing workers restart with each new chart version and each change of the catalog configuration or the worker Pods, not when only `standing.replicas` changes. Switching the mode, removing the group (set it to `null`, for example `taskWorkers.groups.snapshots-and-orphans: null`) or uninstalling the chart deletes the group's ScaledJob or Deployment, and Kubernetes stops its running workers with it. Lakekeeper tries a task that stops this way again later.

### Groups

Each group gets one ScaledJob or Deployment, named `<fullname>-tasks-<group>`. Each worker Pod runs `concurrencyPerQueue` tasks (default 1) of each queue of its group at the same time. If one queue needs much more memory than the others, give it a group of its own, so that only its Pods are large, and remove it from the shipped group:

```yaml
taskWorkers:
  groups:
    snapshots-and-orphans:
      mode: keda
      queues: [expire_snapshots]
    orphans:
      mode: keda
      queues: [remove_orphan_files]
      resources: { cpu: "1", memory: 8Gi }
      keda: { maxJobs: 1 }
```

Each queue can be in at most one group with `keda` or `standing`. The queues are `soft_deletion`, `tabular_purge` and `task_log_cleanup`, and with Lakekeeper Plus also `expire_snapshots` and `remove_orphan_files`. The chart refuses other names. A group name has lower case letters, digits and hyphens, and starts with a letter. `nodeSelector`, `tolerations` and `affinity` of a group replace the `taskWorkers.*` values for that group, and its `extraEnv` is added after `taskWorkers.extraEnv`.

By default, each catalog Pod runs 2 tasks of each of these queues at the same time. The worker Pods of a group run `concurrencyPerQueue` tasks of each queue per Pod, in at most `keda.maxJobs` Pods or in `standing.replicas` Pods. If tasks wait too long after the move, raise one of these three settings.

### Memory

Each worker Pod needs memory for `concurrencyPerQueue` tasks of each queue of its group at the same time. Snapshot expiration and orphan file removal need more memory for tables with more files. The default of 4 GiB (`resources.memory`) is a starting point. If a worker Pod runs out of memory, Kubernetes stops it (`OOMKilled`), and the catalog Pods keep running. Then raise `resources.memory` of the group.

### Database Connections

Each worker Pod opens up to 3 read and 2 write connections to Postgres for each task it can run at the same time (`concurrencyPerQueue` times the number of queues of its group), and 2 more of each for itself. A Pod of `snapshots-and-orphans` opens up to 14 connections (8 read and 6 write). Make sure Postgres allows them for every worker Pod that can run at the same time (`keda.maxJobs` or `standing.replicas` of each group). With the defaults, that is 28 connections with `keda` and 14 with `standing`.

## Requirements

| Repository | Name | Version |
|------------|------|---------|
| https://groundhog2k.github.io/helm-charts/ | postgresql(postgres) | 1.6.9 |
| https://openfga.github.io/helm-charts | openfga(openfga) | 0.4.1 |

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| OPABridge.adminUsers | list | `[]` | Trino admin users with full access to all system schemas/tables across all catalogs, including FilterViewQueryOwnedBy for all users. Specify Trino user IDs (typically OIDC subject) as a list. |
| OPABridge.allowUnmanagedCatalogs | bool | `false` | Allow access to unmanaged catalogs (catalogs not configured in trino_catalog). When Trino has multiple authorizers configured, ALL authorizers must allow an action for it to succeed. If Trino uses catalogs managed by other authorizers (not Lakekeeper), set this to true. |
| OPABridge.catalogs | list | `[]` | Trino catalog to Lakekeeper warehouse mappings. Each entry maps a Trino catalog name to a Lakekeeper warehouse. |
| OPABridge.customPolicies | object | `{}` | Custom OPA policies. Map of policy filenames to policy content. |
| OPABridge.enabled | bool | `false` | if the Lakekeeper OPA Bridge is deployed. OPA is launched as a sidecar container. |
| OPABridge.extraArgs | list | `[]` |  |
| OPABridge.extraEnv | list of <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#envvar-v1-core">envvar-v1-core</a></html> | `[]` |  extra variables for the OPA container |
| OPABridge.extraEnvFrom | list of <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#envfromsource-v1-core">envfromsource-v1-core</a></html> | `[]` |  extra variables for the OPA container |
| OPABridge.image.gid | int | `64287` | Group ID for the OPA container. Any non-zero number works with the default OPA image. |
| OPABridge.image.pullPolicy | string | `"IfNotPresent"` | The image pull policy |
| OPABridge.image.repository | string | `"openpolicyagent/opa"` | The image repository to pull from |
| OPABridge.image.tag | string | `"1.22.4"` | The image tag to pull |
| OPABridge.image.uid | int | `64287` | User ID for the OPA container. Any non-zero number works with the default OPA image. |
| OPABridge.lakekeeper | object | `{"clientId":"","clientIdSecretKey":"clientId","clientSecret":"","clientSecretSecretKey":"clientSecret","existingSecret":"","scope":"lakekeeper","scopeSecretKey":"scope","tokenEndpoint":"","tokenEndpointSecretKey":"tokenEndpoint","url":"http://localhost:8181"}` | Configuration for connecting to Lakekeeper instance. |
| OPABridge.lakekeeper.clientId | string | `""` | The client ID used for authentication with the IdP (Client Credentials Flow). |
| OPABridge.lakekeeper.clientIdSecretKey | string | `"clientId"` | Key within existingSecret containing the client ID |
| OPABridge.lakekeeper.clientSecret | string | `""` | The client secret used for authentication with the IdP (Client Credentials Flow). |
| OPABridge.lakekeeper.clientSecretSecretKey | string | `"clientSecret"` | Key within existingSecret containing the client secret |
| OPABridge.lakekeeper.existingSecret | string | `""` | Name of an existing secret containing Lakekeeper authentication credentials. If set, tokenEndpoint, clientId, clientSecret, and scope will be read from this secret. |
| OPABridge.lakekeeper.scope | string | `"lakekeeper"` | The scope specified in the client credentials flow. |
| OPABridge.lakekeeper.scopeSecretKey | string | `"scope"` | Key within existingSecret containing the scope |
| OPABridge.lakekeeper.tokenEndpoint | string | `""` | The URL of the token endpoint of the identity provider. Example: http://localhost:30080/realms/iceberg/protocol/openid-connect/token |
| OPABridge.lakekeeper.tokenEndpointSecretKey | string | `"tokenEndpoint"` | Key within existingSecret containing the token endpoint |
| OPABridge.lakekeeper.url | string | `"http://localhost:8181"` | The URL where OPA can reach the Lakekeeper instance. |
| OPABridge.maxBatchCheckSize | int | `1000` | Maximum number of checks per batch-check request to Lakekeeper. Lakekeeper server limit is 1000. |
| OPABridge.opaConfig | object | `{"caching":{"inter_query_builtin_cache":{"max_size_bytes":104857600,"stale_entry_eviction_period_seconds":60}}}` | Additional configuration options for OPA. Please check the OPA documentation for the available options. The policies cache Lakekeeper responses per Trino query. OPA never evicts expired entries by default, so the chart evicts them every 60s. `max_size_bytes` only applies to serialized entries (the bundled policies use `caching_mode: deserialized`). |
| OPABridge.resources | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#resourcerequirements-v1-core">resource requirements</a></html> | `{}` |  resources for the OPA sidecar container of the catalog pod |
| OPABridge.service.annotations | object | `{}` | OPA service annotations |
| OPABridge.service.externalPort | int | `8282` | OPA service external port |
| OPABridge.service.loadBalancerIP | string | `""` | OPA service ip of the load balancer service. Only used when `type: LoadBalancer` |
| OPABridge.service.loadBalancerSourceRanges | list | `[]` | Source ip ranges for the OPA services. Only used when `type: LoadBalancer` |
| OPABridge.service.nodePort | object | `{"opa":""}` | OPA service node port Only used when `type: NodePort` |
| OPABridge.service.sessionAffinity | string | `"None"` | OPA service session affinity |
| OPABridge.service.sessionAffinityConfig | object | `{}` | OPA service session affinity config |
| OPABridge.service.type | string | `"ClusterIP"` | OPA service type |
| additionalLabels | object | `{}` | Additional labels to add to all resources |
| auth.k8s.audience | string | `""` | The expected Audience of the Kubernetes Service Account. The aud (audience) claim of the JWT token must match this value. If oauth2 and kubernetes authentication are enabled, this value must be specified. Most clusters can use the default value of `https://kubernetes.default.svc`. |
| auth.k8s.createClusterRoleBinding | bool | `true` | If true and `auth.k8s.enabled` is true, a ClusterRoleBinding is created that allows lakekeeper to introspect tokens. |
| auth.k8s.enabled | bool | `false` | If true, kubernetes service accounts can authenticate to Lakekeeper. This option is compatible with `auth.oauth2` - multiple IdPs (OIDC and Kubernetes) can be enabled simultaneously. |
| auth.k8s.legacyEnabled | bool | `false` | If true, will set LAKEKEEPER__KUBERNETES_AUTHENTICATION_ACCEPT_LEGACY_SERVICEACCOUNT to true This option will allow accepting tokens with `iss` claim set to kubernetes/serviceaccount |
| auth.oauth2 | object | `{"additionalIssuers":[],"audience":"","providerUri":"","ui":{"clientID":"","resource":"","scopes":""}}` | Configuration for the authentication of the catalog. If `auth.oauth2.providerUri` is not set and `auth.kubernetes.enabled` is false, authentication is disabled. |
| auth.oauth2.additionalIssuers | list | `[]` | Additional allow OIDC issuers. The issuer defined in the issuer field of the ``.well-known/openid-configuration`` is always trusted. `additionalIssuers` has no effect if `providerUri` is not set. |
| auth.oauth2.audience | string | `""` | The expected Audience of the OIDC App of lakekeeper. The aud (audience) claim of the JWT token must match this value. Typically this is the Client ID. |
| auth.oauth2.providerUri | string | `""` | If set, access to rest endpoints is secured via an external OIDC-capable IdP. The IdP must expose `{provider_url}/.well-known/openid-configuration` and the openid-configuration needs to have the jwks_uri and issuer defined. For keycloak set: https://keycloak.local/realms/test For Entra-ID set: https://login.microsoftonline.com/{your-tenant-id}/v2.0 |
| auth.oauth2.ui.clientID | string | `""` | Client ID used for the Authorization Code Flow of the UI. Required if Authentication is enabled. |
| auth.oauth2.ui.resource | string | `""` | Resource to request |
| auth.oauth2.ui.scopes | string | `""` | Space separated scopes to request |
| authz.backend | string | `"allowall"` | type of the authorization backend. Available values: "openfga", "allowall", "cedar" Authorization must not change after bootstrapping! If type "openfga" is chose, consider setting `internalOpenFGA` to true to deploy an OpenFGA instance as a subchart. |
| authz.openfga.apiKey | string | `""` | API Key used to authenticate with OpenFGA. This is used for pre-shared key authentication.cc If `clientId` is set, the `apiKey` is ignored. |
| authz.openfga.clientId | string | `""` | Client ID used to authenticate with OpenFGA. This is used for OIDC authentication. |
| authz.openfga.clientIdSecret | string | `""` | the name of a pre-created secret containing the OIDC Client ID |
| authz.openfga.clientIdSecretKey | string | `"client-id"` | the key within `openfga.clientIdSecret` containing the client-id string |
| authz.openfga.clientSecret | string | `""` | Client Secret used to authenticate with OpenFGA. This is used for OIDC authentication. |
| authz.openfga.clientSecretSecret | string | `""` | the name of a pre-created secret containing the OIDC Client Secret |
| authz.openfga.clientSecretSecretKey | string | `"client-secret"` | the key within `openfga.clientSecretSecret` containing the client-secret string |
| authz.openfga.endpoint | string | `""` | OpenFGA Endpoint (gRPC) Set automatically if `internalOpenFGA` is true. |
| authz.openfga.store | string | `""` | Name of the Store to use in OpenFGA Defaults to "lakekeeper" |
| authz.openfga.tokenEndpoint | string | `""` | OIDC token endpoint used to authenticate with OpenFGA. Used when exchanging client credentials for an access token for OpenFGA. Required if Client ID is set. |
| catalog.affinity | object | `{}` | affinity for the catalog Pods |
| catalog.annotations | object | `{}` | Annotations for the catalog Deployment |
| catalog.autoscaling.enabled | bool | `false` | if the HorizontalPodAutoscaler is enabled for the catalog Pods |
| catalog.autoscaling.maxReplicas | int | `2` | maximum number of replicas for the catalog Pods |
| catalog.autoscaling.metrics | list | `[]` | metrics for the HorizontalPodAutoscaler |
| catalog.command | list | `[]` | Overwrite the command of the catalog container. If not set, the default entrypoint of the image is used |
| catalog.config | object | `{}` | Configuration options for the catalog. Please check the documentation for the available options. https://docs.lakekeeper.io/docs/nightly/configuration/ Configuration items are mounted as environment variables. |
| catalog.containerSecurityContext | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#podsecuritycontext-v1-core">podsecuritycontext-v1-core</a></html> | `{}` |  security context for the catalog container. `runAsUser` is ignored, please set with `catalog.image.uid`, `runAsGroup` is ignored, please set with `catalog.image.gid` |
| catalog.dbMigrations.annotations | object | `{}` | Annotations for the migration job |
| catalog.dbMigrations.enabled | bool | `true` | if the db-migrations Job is created. if `false`, you will need to ensure `lakekeeper migrate` runs before the catalog pods start. |
| catalog.dbMigrations.extraInitContainers | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#container-v1-core">container</a></html> | `[]` |  extra init-containers for the migration Pod |
| catalog.dbMigrations.labels | object | `{}` | Labels for the catalog migration job |
| catalog.dbMigrations.podAnnotations | object | `{}` | Annotations for the migration pod |
| catalog.dbMigrations.podLabels | object | `{}` | Labels for the migration pod |
| catalog.dbMigrations.resources | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#resourcerequirements-v1-core">resource requirements</a></html> | `{}` |  resources for the catalog container of the catalog pod |
| catalog.dbMigrations.ttlSecondsAfterFinished | int | `nil` | Time in seconds a finished db-migration Job is kept before Kubernetes deletes it (`ttlSecondsAfterFinished`). If unset, finished Jobs are kept indefinitely. Mainly useful with `helmWait: true`, where a new Job is created per release revision. In hook mode (`helmWait: false`) Helm and ArgoCD wait on the Job, so use a TTL of at least a few minutes to avoid the Job being deleted before its result is read. |
| catalog.extraContainers | list of <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#container-v1-core">containers</a></html> | `[]` |  extra containers for the catalog Pods |
| catalog.extraEnv | list of <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#envvar-v1-core">envvar-v1-core</a></html> | `[]` |  extra variables for the catalog Pods. Optimize and task workers get them too, see `optimizeWorkers.extraEnv` and `taskWorkers.extraEnv`. |
| catalog.extraEnvFrom | list of <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#envfromsource-v1-core">envfromsource-v1-core</a></html> | `[]` |  extra variables for the catalog Pods |
| catalog.extraInitContainers | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#container-v1-core">container</a></html> | `[]` |  extra init-containers for the catalog Pods |
| catalog.extraVolumeMounts | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#volumemount-v1-core">volume mount</a></html> | `[]` |  extra VolumeMounts for the catalog Pods |
| catalog.extraVolumes | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#volume-v1-core">volume</a></html> | `[]` |  extra Volumes for the catalog Pods |
| catalog.image.gid | int | `65534` | 65534 = nobody of google container distroless |
| catalog.image.pullPolicy | string | `"IfNotPresent"` | The image pull policy |
| catalog.image.repository | string | `nil` | The image repository to pull from Chart sets this to quay.io/vakamo/lakekeeper-plus when `lakekeeper.edition` set to `plus` |
| catalog.image.tag | string | `nil` | The image tag to pull |
| catalog.image.uid | int | `65532` | 65532 = nonroot of google container distroless |
| catalog.ingress.annotations | object | `{}` | annotations for the catalog Ingress |
| catalog.ingress.enabled | bool | `false` | if we should deploy Ingress resources |
| catalog.ingress.host | string | `""` | the hostname for the catalog Ingress. For example, `data.example.com`. |
| catalog.ingress.ingressClassName | string | `""` | the Ingress Class for the catalog Ingress |
| catalog.ingress.labels | object | `{}` | additional labels for the catalog Ingress |
| catalog.ingress.path | string | `""` | the path for the catalog Ingress. To host the catalog at the url `https://data.example.com/iceberg-catalog`, set `path: "/iceberg-catalog"`. If a path is set, the ingress must strip the path before forwarding to the service! This helm-chart does not take care of this, as it depends on the type of Ingress Controller used. For example, for NGINX Ingress Controller, set the annotation `nginx.ingress.kubernetes.io/rewrite-target: /` |
| catalog.ingress.tls.enabled | bool | `false` | enable TLS termination for the catalog Ingress |
| catalog.ingress.tls.secretName | string | `""` | the name of a pre-created Secret containing a TLS private key and certificate |
| catalog.initContainers.checkDb.resources | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#resourcerequirements-v1-core">resource requirements</a></html> | `{}` |  resource requests/limits for the "check-db" init-containers. In optimize worker Jobs, `check-db` gets the CPU and memory of the class. |
| catalog.labels | object | `{}` | Labels for the catalog Deployment |
| catalog.livenessProbe.enabled | bool | `true` | if the liveness probes of the catalog Pods are enabled |
| catalog.livenessProbe.failureThreshold | int | `5` |  |
| catalog.livenessProbe.initialDelaySeconds | int | `1` |  |
| catalog.livenessProbe.periodSeconds | int | `5` |  |
| catalog.livenessProbe.timeoutSeconds | int | `5` |  |
| catalog.nodeSelector | <html><a href="https://kubernetes.io/docs/concepts/scheduling-eviction/assign-pod-node/#nodeselector"> | `{}` |  node selector configs for the catalog Pods |
| catalog.podAnnotations | object | `{}` | Pod annotations for the catalog Deployment |
| catalog.podDisruptionBudget.enabled | bool | `false` | if a PodDisruptionBudget resource is created for the catalog |
| catalog.podDisruptionBudget.maxUnavailable | string | `""` | the maximum unavailable pods/percentage for the catalog |
| catalog.podDisruptionBudget.minAvailable | string | `""` | the minimum available pods/percentage for the catalog |
| catalog.podLabels | object | `{}` | Pod labels for the catalog Deployment |
| catalog.podSecurityContext | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#podsecuritycontext-v1-core">podsecuritycontext-v1-core</a></html> | `{}` |  security context for the catalog Pods. `runAsUser` and `runAsGroup` are ignored for the catalog container, please set with `catalog.image.uid` and `catalog.image.gid` |
| catalog.priorityClassName | string | `nil` | Kubernetes priority class for scheduling |
| catalog.prometheus.port | int | `9000` |  |
| catalog.prometheus.setScrapeAnnotations | bool | `false` | Adds the prometheus.io/port and prometheus.io/scrape annotations to the catalog Pods. |
| catalog.readinessProbe.enabled | bool | `true` | if the readiness probes of the catalog Pods are enabled |
| catalog.readinessProbe.failureThreshold | int | `5` |  |
| catalog.readinessProbe.initialDelaySeconds | int | `1` |  |
| catalog.readinessProbe.periodSeconds | int | `5` |  |
| catalog.readinessProbe.timeoutSeconds | int | `5` |  |
| catalog.replicas | int | `1` | Number of replicas to deploy. Replicas are stateless. |
| catalog.resources | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#resourcerequirements-v1-core">resource requirements</a></html> | `{}` |  resources for the catalog container of the catalog pod |
| catalog.safeToEvict | bool | `true` | if we add the annotation: "cluster-autoscaler.kubernetes.io/safe-to-evict" = "true" |
| catalog.service.annotations | object | `{}` | catalog service annotations |
| catalog.service.externalPort | int | `8181` | catalog service external port |
| catalog.service.loadBalancerIP | string | `""` | catalog service ip of the load balancer service. Only used when `type: LoadBalancer` |
| catalog.service.loadBalancerSourceRanges | list | `[]` | Source ip ranges for the catalog services. Only used when `type: LoadBalancer` |
| catalog.service.nodePort | object | `{"http":"","metrics":""}` | catalog service node port Only used when `type: NodePort` |
| catalog.service.sessionAffinity | string | `"None"` | catalog service session affinity |
| catalog.service.sessionAffinityConfig | object | `{}` | catalog service session affinity config |
| catalog.service.type | string | `"ClusterIP"` | catalog service type |
| catalog.strategy | <html><a href="https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#strategy">deployment strategy</a></html> | `{"rollingUpdate":{"maxSurge":"25%","maxUnavailable":0},"type":"RollingUpdate"}` |  for the catalog Deployment. By default, the db-migration Job runs while the old pods still serve. For long migrations, concurrent writes can make the migration roll back and retry. `type: Recreate` stops all old pods first, so reads also pause until the migration is done. For write-heavy deployments that need reads during the upgrade, use the two-step upgrade with read-only mode instead (see for example "Upgrading to Chart 0.13" in the README). `rollingUpdate` is only used with `type: RollingUpdate`. |
| catalog.terminationPeriod | int | `60` | how many seconds to wait after SIGTERM before SIGKILL of the catalog (`terminationGracePeriodSeconds`). |
| catalog.tolerations | <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#toleration-v1-core">toleration</a></html> | `[]` |  tolerations for the catalog Pods |
| catalog.topologySpreadConstraints | <html><a href="https://kubernetes.io/docs/concepts/scheduling-eviction/topology-spread-constraints/">topologySpreadConstraints</a></html> | `[]` |  topology spread constraints the catalog Pods |
| clusterDomain | string | `"cluster.local"` | kubernetes cluster domain name. Used for service discovery in the catalog. |
| externalDatabase.database | string | `"catalog"` |  |
| externalDatabase.host_read | string | `"localhost"` | hostname to use for read instances of the external database |
| externalDatabase.host_write | string | `"localhost"` | hostname to use for write instances of the external database. For single read/write instances, this should be the same as `host_read` |
| externalDatabase.password | string | `""` |  |
| externalDatabase.passwordSecret | string | `""` |  |
| externalDatabase.passwordSecretKey | string | `"postgresql-password"` |  |
| externalDatabase.port | int | `5432` |  |
| externalDatabase.type | string | `"postgres"` | the type of external database. allowed values: "postgres" |
| externalDatabase.user | string | `"catalog"` |  |
| externalDatabase.userSecret | string | `""` |  |
| externalDatabase.userSecretKey | string | `"postgresql-user"` |  |
| fullnameOverride | string | `<release-name>-<chart-name>` | Override the fully qualified chart name. |
| helmWait | bool | `false` | If true, set the annotation helm-hook-enabled: "false" for jobs that need to run before the catalog is started. If this is false, helm install --wait will not work. |
| imagePullSecrets | list of <html><a href="https://kubernetes.io/docs/tasks/configure-pod-container/pull-image-private-registry/">image pull secrets</a></html> | `[]` |  pull secrets for private repositories |
| internalOpenFGA | bool | `false` | if an OpenFGA instance is deployed as a subchart. When setting `internalOpenFGA` to true, the `openfga` subchart is deployed. |
| lakekeeper.edition | string | `"core"` | Lakekeeper Edition to use (core|plus). Lakekeeper Plus requires a valid license. |
| lakekeeper.licenseKey | string | `""` | License key for Lakekeeper Plus. We strongly recommend using a Kubernetes secret instead by setting `lakekeeper.useLicenseSecret: true` and creating the secret separately. If both licenseKey and useLicenseSecret are set, the secret takes precedence. |
| lakekeeper.licenseSecretKey | string | `"license-key"` | Key within the secret to store the license key. Only used if `lakekeeper.useLicenseSecret` is true. |
| lakekeeper.licenseSecretName | string | `"lakekeeper-license"` | Name of the secret to store the license key. Only used if `lakekeeper.useLicenseSecret` is true. |
| lakekeeper.useLicenseSecret | bool | `true` | If true, the license key is stored in a Kubernetes secret. If false, the license key is passed as an environment variable. We recommend setting this to true. |
| nameOverride | string | `<chart-name>` | Override the name of the chart. |
| openfga.datastore.engine | string | `"postgres"` |  |
| openfga.datastore.migrationType | string | `"initContainer"` |  |
| openfga.datastore.uriSecret | string | `"lakekeeper-openfga-pg-svcbind-postgres"` |  |
| openfga.extraEnvVars[0].name | string | `"OPENFGA_CACHE_CONTROLLER_ENABLED"` |  |
| openfga.extraEnvVars[0].value | string | `"true"` |  |
| openfga.extraEnvVars[1].name | string | `"OPENFGA_CHECK_QUERY_CACHE_ENABLED"` |  |
| openfga.extraEnvVars[1].value | string | `"true"` |  |
| openfga.extraEnvVars[2].name | string | `"OPENFGA_CHECK_ITERATOR_CACHE_ENABLED"` |  |
| openfga.extraEnvVars[2].value | string | `"true"` |  |
| openfga.extraEnvVars[3].name | string | `"OPENFGA_LIST_OBJECTS_ITERATOR_CACHE_ENABLED"` |  |
| openfga.extraEnvVars[3].value | string | `"false"` |  |
| openfga.migrate.annotations."argocd.argoproj.io/hook" | string | `"Sync"` |  |
| openfga.migrate.annotations."argocd.argoproj.io/sync-wave" | string | `"0"` |  |
| openfga.migrate.annotations."helm.sh/hook" | string | `"post-install, post-upgrade, post-rollback"` |  |
| openfga.postgresql.enabled | bool | `true` |  |
| openfga.postgresql.fullnameOverride | string | `"lakekeeper-openfga-pg"` |  |
| openfga.postgresql.global.security.allowInsecureImages | bool | `true` |  |
| openfga.postgresql.image.registry | string | `"quay.io"` |  |
| openfga.postgresql.image.repository | string | `"lakekeeper/postgresql"` |  |
| openfga.postgresql.image.tag | string | `"15.4.0-debian-11-r45"` |  |
| openfga.postgresql.serviceBindings.enabled | bool | `true` |  |
| openfga.replicaCount | int | `1` |  |
| optimizeWorkers.affinity | object | `{}` | Affinity of the worker Pods. |
| optimizeWorkers.databasePoolConnections | int | `2` | Database connections of each worker, per pool (read and write). |
| optimizeWorkers.drainTimeout | string | `"0s"` | How long running tasks continue after SIGTERM (`LAKEKEEPER__TASK_DRAIN_TIMEOUT`). With `0s`, a running compaction stops at once and continues about 2 minutes later without counting as a failed attempt. Where nodes give pods time to stop (node upgrades, `kubectl drain`), set it so the run can commit (`300s` is enough for most tables), and set `terminationGracePeriodSeconds` at least 30 seconds higher. Keep `0s` on spot or preemptible nodes. |
| optimizeWorkers.enabled | bool | `false` | Run optimize workers for each size class, see `optimizeWorkers.mode`. Sets `LAKEKEEPER__OPTIMIZE__AVAILABLE=true` and the size class list on the catalog Pods and the workers. |
| optimizeWorkers.extraEnv | list | `[]` | Additional `env` of the workers. The workers also get `catalog.config` and `catalog.extraEnv`, except the names the chart sets only for workers (such as the task worker counts and the drain timeout). A name set more than once takes its last value: `catalog.extraEnv` overrides the chart, this overrides `catalog.extraEnv`, and the class `extraEnv` overrides this. |
| optimizeWorkers.extraEnvFrom | list | `[]` | Additional `envFrom` of the workers and their `check-db` init container, after `catalog.extraEnvFrom`. |
| optimizeWorkers.extraInitContainers | list of <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#container-v1-core">containers</a></html> | `[]` |  Extra init containers of the worker Pods, before `check-db`. Also takes native sidecars (`restartPolicy: Always`, Kubernetes 1.29 or later), for example a Vault agent. There is no key for regular extra containers: a container that keeps running keeps the Job from completing. |
| optimizeWorkers.extraVolumeMounts | list | `[]` | Additional volume mounts of the worker container and its `check-db` init container, after `catalog.extraVolumeMounts`. |
| optimizeWorkers.extraVolumes | list | `[]` | Additional volumes of the worker Pods, after `catalog.extraVolumes`. |
| optimizeWorkers.keda.activeDeadlineSeconds | int | `nil` | Kubernetes stops a Job that runs longer than this, in seconds (`activeDeadlineSeconds`). Empty: `keda.maxLifetime` plus the run limit of an optimize run (3600 seconds) plus 600 seconds to start. A value you set must be at least that. |
| optimizeWorkers.keda.failedJobsHistoryLimit | int | `10` | Number of failed Jobs KEDA keeps. |
| optimizeWorkers.keda.idleExitAfter | string | `"180s"` | A worker Job stops after it ran no task for this long (`LAKEKEEPER__TASK_IDLE_EXIT_AFTER`). |
| optimizeWorkers.keda.maxLifetime | string | `"3600s"` | A worker Job stops taking tasks this long after it started (`LAKEKEEPER__TASK_MAX_LIFETIME`). A task picked just before can keep it running for up to the run limit of an optimize run (1 hour) after that. |
| optimizeWorkers.keda.pollingInterval | int | `15` | How often KEDA asks the demand endpoint, in seconds. |
| optimizeWorkers.keda.successfulJobsHistoryLimit | int | `3` | Number of finished Jobs KEDA keeps. |
| optimizeWorkers.mode | string | `"keda"` | How the workers of every size class run. `keda`: a KEDA ScaledJob per class starts Jobs only while tasks of the class wait or run, up to `keda.maxJobs`. A Job ends after `keda.idleExitAfter` without tasks. Nodes are free while there is nothing to do. Requires KEDA in the cluster; the chart also renders a ClusterIP Service `<fullname>-metrics` that KEDA reads the demand from. `standing`: a Deployment per class runs `standing.replicas` workers all the time, so tasks start at once. No KEDA needed. The workers restart with each new chart version and each change of the catalog configuration or the worker Pods, not when only `standing.replicas` changes. |
| optimizeWorkers.nodeSelector | object | `{}` | Node selector of the worker Pods. |
| optimizeWorkers.podAnnotations | object | `{}` | Annotations of the worker Pods. KEDA Job Pods always get `karpenter.sh/do-not-disrupt: "true"` and `cluster-autoscaler.kubernetes.io/safe-to-evict: "false"`; a value for these two keys here is ignored. Standing Pods get `cluster-autoscaler.kubernetes.io/safe-to-evict: "true"`, so that they do not keep a node; a value here wins. For what happens to a running task when a node is drained, see `drainTimeout`. |
| optimizeWorkers.podLabels | object | `{}` | Labels of the worker Pods. |
| optimizeWorkers.priorityClassName | string | `nil` | Priority class of the worker Pods. |
| optimizeWorkers.sizeClasses | list | `[{"keda":{"maxJobs":2},"name":"small","resources":{"cpu":"2","memory":"8Gi"},"standing":{"replicas":1}}]` | Size classes. A list, so that your list replaces the default class. Lakekeeper estimates the CPUs and memory each optimize task needs and sends it to the smallest class that fits. A task larger than every class runs in the largest class and takes more runs. If a task turns out larger than its class, or its worker runs out of memory, it moves to a larger class. Tasks of a class whose Pods cannot start wait; they do not move to a smaller class. `name` (lower case letters, digits and hyphens, starting with a letter and not ending with a hyphen) names the class and its Kubernetes resources. `resources.cpu` (whole CPUs) and `resources.memory` are the request and the limit of the worker Pod. Every class needs the same memory per CPU and a different number of CPUs. We recommend at least `4Gi` per CPU: with less, a worker uses fewer CPUs than its class has. `keda.maxJobs` is the largest number of Jobs KEDA runs of this class at the same time (`mode: keda`). `standing.replicas` is the number of workers that always run for this class (`mode: standing`). A class can keep both, so that switching the mode needs no other change. `nodeSelector`, `tolerations` and `affinity` of a class replace the `optimizeWorkers.*` values for that class; `extraEnv` of a class is added after `optimizeWorkers.extraEnv`. `spill` of a class can set `type`, `size` and `pvc`, which override `optimizeWorkers.spill` for that class. |
| optimizeWorkers.spill.pvc.storageClassName | string | `""` | Storage class of the claims. Empty: the cluster's default storage class. |
| optimizeWorkers.spill.sizePerCpu | string | `"4Gi"` | Size of the spill disk per CPU of a class. A worker with more CPUs sorts more data at once. A class can set `spill.size` instead. The worker's spill limit (`LAKEKEEPER__OPTIMIZE__SPILL_DISK_LIMIT_BYTES`) is 90 % of the size. |
| optimizeWorkers.spill.type | string | `"local"` | `local`: an `emptyDir` on the node's disk. The Pod requests its size as `ephemeral-storage`, so it starts only on a node with that much free disk. `pvc`: a PersistentVolumeClaim for each Pod. Kubernetes deletes it with the Pod; with KEDA, when KEDA deletes the finished Job, see `keda.successfulJobsHistoryLimit` and `keda.failedJobsHistoryLimit`. Use it when node disks are too small. The Pods get the `fsGroup` `catalog.image.gid`, unless `catalog.podSecurityContext` sets one. |
| optimizeWorkers.terminationGracePeriodSeconds | int | `60` | Grace period of the worker Pods. Must be at least 30 seconds above `drainTimeout`. |
| optimizeWorkers.tolerations | list | `[]` | Tolerations of the worker Pods. |
| postgresql.enabled | bool | `true` | if the `groundhog2k/postgres` chart is used. [WARNING] embedded Postgres is NOT recommended for production. Use an external database instead. set to `false` if using `externalDatabase.*` |
| postgresql.nameOverride | string | `"lakekeeper-pg"` |  |
| postgresql.service.port | int | `5432` |  |
| postgresql.settings.existingSecret | string | `nil` | Optional existing secret for the Postgrest superuser |
| postgresql.settings.superuser.secretKey | string | `nil` | Key of existingSecret for the Superuser name |
| postgresql.settings.superuser.value | string | `nil` | Superuser name (if no existingSecret was specified) - defaults to "postgres" |
| postgresql.settings.superuserPassword.secretKey | string | `nil` | Key of existingSecret for the Superuser password |
| postgresql.settings.superuserPassword.value | string | `"password"` | Password of Superuser (if no existingSecret was specified) |
| postgresql.storage.accessModes[0] | string | `"ReadWriteOnce"` |  |
| postgresql.storage.className | string | `nil` | the StorageClass used by the PVC |
| postgresql.storage.requestedSize | string | `"5Gi"` | Size for new PVC, when no existing PVC is used if `null`, data will be LOST as postgres Pods restart |
| postgresql.userDatabase.existingSecret | string | `nil` | Optional existing secret with database name, user and password |
| postgresql.userDatabase.name.secretKey | string | `nil` | Key of the existingSecret with database name |
| postgresql.userDatabase.name.value | string | `"lakekeeper"` | Name of the user database (if no existingSecret was specified) - defaults to "lakekeeper" |
| postgresql.userDatabase.password.secretKey | string | `nil` | Key of the existingSecret with password of created user |
| postgresql.userDatabase.password.value | string | `"password"` | Password of created user (if no existingSecret was specified) - defaults to "password" |
| postgresql.userDatabase.user.secretKey | string | `nil` | Key of the existingSecret with database user |
| postgresql.userDatabase.user.value | string | `"lakekeeper"` | User name with full access to user database (if no existingSecret was specified) - defaults to "lakekeeper" |
| secretBackend.kv2.password | string | `""` | password for authentication consider using a secret for the password |
| secretBackend.kv2.passwordSecret | string | `""` | the name of a pre-created secret containing the KV2 password |
| secretBackend.kv2.passwordSecretKey | string | `"password"` | the key within `kv2.passwordSecret` containing the password string |
| secretBackend.kv2.secretMount | string | `"kv/data/iceberg"` | path to the secret mount in the KV2 secret store. |
| secretBackend.kv2.url | string | `""` | the URL of the KV2 secret store |
| secretBackend.kv2.user | string | `""` | user name for authentication |
| secretBackend.kv2.userSecret | string | `""` | the name of a pre-created secret containing the KV2 user |
| secretBackend.kv2.userSecretKey | string | `"username"` | the key within `kv2.userSecret` containing the user string |
| secretBackend.postgres.encryptionKeySecret | string | `""` | Name of the secret containing the encryption key. If not set, a random key is generated and stored in a secret. We recommend setting this to a pre-existing secret. If you loose the key, you loose access to all secrets. If this secret is not set here, we use helm's lookup function to not change the key on every upgrade. This is incompatible with some kubernetes tools such as ArgoCD: https://github.com/argoproj/argo-cd/issues/5202 Please ensure that you have the `encryptionKeySecret` field set if helm's lookup is not supported in your tool. |
| secretBackend.postgres.encryptionKeySecretKey | string | `"encryptionKey"` | Name of the key within `encryptionKeySecret` containing the encryption key string |
| secretBackend.type | string | `"Postgres"` | the type of secret store to use. Available values: "Postgres", "KV2" |
| serviceAccount.annotations | object | `{}` | Annotations to add to the service account |
| serviceAccount.automount | bool | `true` | Option to opt-out of the default behavior of service account token auto-mounting. |
| serviceAccount.create | bool | `true` | Specifies whether a service account should be created. If `false`, you must create the you must create the service account outside this chart with name: `serviceAccount.name` |
| serviceAccount.name | string | `""` | Name of the service account to use. If not set and create is true, a name is generated using the fullname |
| taskWorkers.affinity | object | `{}` | Affinity of the worker Pods. |
| taskWorkers.drainTimeout | string | `"0s"` | How long running tasks continue after SIGTERM (`LAKEKEEPER__TASK_DRAIN_TIMEOUT`). With `0s`, a running task stops at once, and Lakekeeper tries it again later. |
| taskWorkers.extraEnv | list | `[]` | Additional `env` of the workers. The workers also get `catalog.config` and `catalog.extraEnv`, except the names the chart sets only for workers (such as the task worker counts and the drain timeout). A name set more than once takes its last value: `catalog.extraEnv` overrides the chart, this overrides `catalog.extraEnv`, and the group's `extraEnv` overrides this. |
| taskWorkers.extraEnvFrom | list | `[]` | Additional `envFrom` of the workers and their `check-db` init container, after `catalog.extraEnvFrom`. |
| taskWorkers.extraInitContainers | list of <html><a href="https://kubernetes.io/docs/reference/generated/kubernetes-api/v1.29/#container-v1-core">containers</a></html> | `[]` |  Extra init containers of the worker Pods, before `check-db`. Also takes native sidecars (`restartPolicy: Always`, Kubernetes 1.29 or later). There is no key for regular extra containers: a container that keeps running keeps the Job from completing. |
| taskWorkers.extraVolumeMounts | list | `[]` | Additional volume mounts of the worker container and its `check-db` init container, after `catalog.extraVolumeMounts`. |
| taskWorkers.extraVolumes | list | `[]` | Additional volumes of the worker Pods, after `catalog.extraVolumes`. |
| taskWorkers.groups | object | `{"snapshots-and-orphans":{"concurrencyPerQueue":1,"keda":{"maxJobs":2},"mode":"catalog","queues":["expire_snapshots","remove_orphan_files"],"resources":{"cpu":"1","memory":"4Gi"},"standing":{"replicas":1}}}` | Groups of task queues, by name, see [Task Workers](#task-workers). The worker Pods of a group run the tasks of all its queues. A map, so that one setting changes a group the chart ships, for example `taskWorkers.groups.snapshots-and-orphans.mode`. |
| taskWorkers.keda.failedJobsHistoryLimit | int | `10` | Number of failed Jobs KEDA keeps for each group. |
| taskWorkers.keda.idleExitAfter | string | `"180s"` | A worker Job stops after none of its queues had a task for this long (`LAKEKEEPER__TASK_IDLE_EXIT_AFTER`). |
| taskWorkers.keda.maxLifetime | string | `nil` | A worker Job stops taking tasks this long after it started (`LAKEKEEPER__TASK_MAX_LIFETIME`). Empty: no limit, which we recommend. Until its running tasks end, KEDA still counts the Job for every queue of its group, so new tasks of the group can wait for them. |
| taskWorkers.keda.pollingInterval | int | `15` | How often KEDA asks the demand endpoint, in seconds. |
| taskWorkers.keda.successfulJobsHistoryLimit | int | `3` | Number of finished Jobs KEDA keeps for each group. |
| taskWorkers.nodeSelector | object | `{}` | Node selector of the worker Pods. |
| taskWorkers.podAnnotations | object | `{}` | Annotations of the worker Pods. KEDA Job Pods always get `karpenter.sh/do-not-disrupt: "true"` and `cluster-autoscaler.kubernetes.io/safe-to-evict: "false"`; a value for these two keys here is ignored. Standing Pods get `cluster-autoscaler.kubernetes.io/safe-to-evict: "true"`, so that they do not keep a node; a value here wins. |
| taskWorkers.podLabels | object | `{}` | Labels of the worker Pods. |
| taskWorkers.priorityClassName | string | `nil` | Priority class of the worker Pods. |
| taskWorkers.terminationGracePeriodSeconds | int | `60` | Grace period of the worker Pods. Must be at least 30 seconds above `drainTimeout`. |
| taskWorkers.tolerations | list | `[]` | Tolerations of the worker Pods. |

----------------------------------------------
Autogenerated from chart metadata using [helm-docs v1.14.2](https://github.com/norwoodj/helm-docs/releases/v1.14.2)