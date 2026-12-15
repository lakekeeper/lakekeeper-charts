#!/usr/bin/env bash
# Render tests for templates that `ct install` cannot cover (KEDA is not installed in CI).
#
#   cases/<name>.yaml       must render; the worker output must equal golden/<name>.yaml
#   cases/fail-<name>.yaml  must fail; the error must contain the text after "# expect: " on its first line
#   With the workers off (the default), the output must have no worker, no OPTIMIZE__ variable and no worker count.
#
# UPDATE=1 rewrites the golden files. Needs `helm dependency build charts/lakekeeper` first.
set -euo pipefail
cd "$(dirname "$0")"
CHART=../../charts/lakekeeper
# The documents of these templates, in this order. `--show-only` fails on a template that renders nothing.
pick() {
  awk -v order="optimize/optimize-scaledjob.yaml optimize/optimize-deployment.yaml task-workers/task-workers-scaledjob.yaml task-workers/task-workers-deployment.yaml catalog/catalog-metrics-service.yaml catalog/catalog-deployment.yaml" '
    BEGIN { n = split(order, want, " ") }
    /^---$/ { k++; next }
    /^# Source: / { src[k] = $3; sub(/^[^\/]+\/templates\//, "", src[k]) }
    { body[k] = body[k] "\n" $0 }
    END { for (i = 1; i <= n; i++) for (j = 1; j <= k; j++) if (src[j] == want[i]) printf "---%s\n", body[j] }'
}
# Checksums, the chart and app version labels and image tags change with every release, not with the templates.
normalize() {
  sed -E -e 's/^( +checksum\/[a-z-]+: ).*/\1<checksum>/' \
    -e 's/^( +helm\.sh\/chart: ).*/\1<chart>/' \
    -e 's/^( +app\.kubernetes\.io\/version: ).*/\1<app-version>/' \
    -e 's/^( +image: [^:]+:).*/\1<tag>/'
}
failed=0
for f in cases/*.yaml; do
  name=$(basename "$f" .yaml)
  if [[ $name == fail-* ]]; then
    expect=$(head -1 "$f" | sed -n 's/^# expect: //p')
    if [[ -z $expect ]]; then
      echo "FAIL $name: the first line must be \"# expect: <part of the error>\""; failed=1
    elif out=$(helm template lk "$CHART" -n lk -f "$f" 2>&1); then
      echo "FAIL $name: rendered, expected an error containing: $expect"; failed=1
    elif [[ $out != *"$expect"* ]]; then
      echo "FAIL $name: error does not contain: $expect"; echo "$out" | tail -3; failed=1
    else
      echo "ok   $name"
    fi
  else
    out=$(helm template lk "$CHART" -n lk -f "$f" | pick | normalize)
    if [ "${UPDATE:-0}" = 1 ]; then
      echo "$out" >"golden/$name.yaml"; echo "upd  $name"
    elif ! diff -u "golden/$name.yaml" <(echo "$out"); then
      echo "FAIL $name: output differs from golden/$name.yaml (UPDATE=1 to accept)"; failed=1
    else
      echo "ok   $name"
    fi
  fi
done
out=$(helm template lk "$CHART" -n lk --set lakekeeper.edition=plus --set lakekeeper.useLicenseSecret=false)
if grep -qE '^kind: ScaledJob|optimize-worker|task-worker|OPTIMIZE__|LAKEKEEPER__TASK_[A-Z_]+_WORKERS' <<<"$out"; then
  echo "FAIL workers-off: the output has a worker, an OPTIMIZE__ variable or a worker count"; failed=1
else
  echo "ok   workers-off"
fi
# `helm upgrade --reuse-values` from chart 0.16 keeps values without the probe type and paths: they fall back to the
# defaults instead of rendering an empty probe. --set x=null drops the key, like the values of the older release.
out=$(helm template lk "$CHART" -n lk --set lakekeeper.edition=plus --set lakekeeper.useLicenseSecret=false \
  --set taskWorkers.groups.snapshots-and-orphans.mode=standing \
  --set catalog.livenessProbe.type=null --set catalog.livenessProbe.path=null --set catalog.readinessProbe.path=null)
if ! grep -q 'tcpSocket:' <<<"$out" || grep -qE '^ +path: *$' <<<"$out"; then
  echo "FAIL probe-fallbacks: values without catalog.livenessProbe.type and the probe paths must render tcpSocket and /health"
  failed=1
else
  echo "ok   probe-fallbacks"
fi
exit $failed
