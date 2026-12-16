# shellcheck shell=bash
# Declarative resource management with Kustomize (base + overlays)
MOD_TITLE="Kustomize: base and overlays"
KZ_DEV=kustomize-dev
KZ_PROD=kustomize-prod
KZ_DIR="$WORKDIR/kustomize"

mod_task() {
  render <<'EOF'
# Deploy applications with Kustomize

Projects `kustomize-dev` and `kustomize-prod` already exist.
Work directory: `@WORKDIR@/kustomize`

```
base/                       deployment.yaml, service.yaml, kustomization.yaml (app "hello")
overlays/dev/               kustomization.yaml (ready to use)
pdb.yaml                    a PodDisruptionBudget you will add to production
```

## Development
1. Render the dev overlay with `oc kustomize` and read the output
2. Deploy the dev overlay (`oc apply -k`). Deployment `hello` runs 1 replica in `kustomize-dev`

## Production
3. Create the overlay `@WORKDIR@/kustomize/overlays/production` with a `kustomization.yaml` that
   uses `../../base` and the PodDisruptionBudget from `pdb.yaml`
   (copy `pdb.yaml` into the overlay directory - a kustomization cannot load files outside its own directory)
4. The overlay must:
   - put every resource in the namespace `kustomize-prod`
   - prefix every resource name with `prod-`
   - add the label `app.kubernetes.io/environment=production` to every resource
   - add the annotation `managed-by=kustomize-gitops` to every resource
   - run 3 replicas
   - set container resources: requests cpu 100m / memory 64Mi, limits cpu 200m / memory 128Mi
5. Deploy the production overlay and confirm that 3 pods run, the labels and the annotation are present
   and the PodDisruptionBudget `prod-hello-pdb` exists in `kustomize-prod`
EOF
}

kz_write_files() {
  mkdir -p "$KZ_DIR/base" "$KZ_DIR/overlays/dev"
  cat > "$KZ_DIR/base/deployment.yaml" <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: hello
  labels:
    app: hello
spec:
  replicas: 1
  selector:
    matchLabels:
      app: hello
  template:
    metadata:
      labels:
        app: hello
    spec:
      containers:
      - name: hello
        image: $IMG_HELLO
        ports:
        - containerPort: 8080
EOF
  cat > "$KZ_DIR/base/service.yaml" <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: hello
  labels:
    app: hello
spec:
  selector:
    app: hello
  ports:
  - port: 8080
    targetPort: 8080
EOF
  cat > "$KZ_DIR/base/kustomization.yaml" <<'EOF'
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
- deployment.yaml
- service.yaml
EOF
  cat > "$KZ_DIR/overlays/dev/kustomization.yaml" <<EOF
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: $KZ_DEV
resources:
- ../../base
EOF
  cat > "$KZ_DIR/pdb.yaml" <<'EOF'
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: hello-pdb
spec:
  minAvailable: 1
  selector:
    matchLabels:
      app: hello
EOF
}

mod_setup() {
  new_project "$KZ_DEV" || return 1
  new_project "$KZ_PROD" || return 1
  rm -rf "${KZ_DIR:?}"
  kz_write_files
}

mod_grade() {
  local d p s b l a
  local lk='{.metadata.labels.app\.kubernetes\.io/environment}'
  section "Development overlay"
  check "oc kustomize renders overlays/dev" "oc kustomize $KZ_DIR/overlays/dev" oc kustomize "$KZ_DIR/overlays/dev"
  check_eq "Deployment hello in $KZ_DEV has 1 ready replica" "cd $KZ_DIR; oc apply -k overlays/dev" \
    "$(jp $KZ_DEV deploy/hello '{.status.readyReplicas}')" 1
  check "Service hello exists in $KZ_DEV" "" oc get svc hello -n $KZ_DEV

  section "Production overlay"
  check "File overlays/production/kustomization.yaml exists" "mkdir -p $KZ_DIR/overlays/production" \
    test -s "$KZ_DIR/overlays/production/kustomization.yaml"
  check "oc kustomize renders overlays/production" "oc kustomize $KZ_DIR/overlays/production" \
    oc kustomize "$KZ_DIR/overlays/production"
  d=deploy/prod-hello
  check_eq "Deployment prod-hello is in $KZ_PROD (name prefix + namespace)" "namePrefix: prod-   namespace: $KZ_PROD" \
    "$(jp $KZ_PROD $d '{.metadata.name}')" prod-hello
  check_eq "prod-hello has 3 replicas" "replicas:  - name: hello  count: 3" "$(jp $KZ_PROD $d '{.spec.replicas}')" 3
  check_ge "prod-hello has 3 ready pods" "oc apply -k overlays/production" "$(jp $KZ_PROD $d '{.status.readyReplicas}')" 3
  check_qty "container cpu request 100m" "patch /spec/template/spec/containers/0/resources" \
    "$(jp $KZ_PROD $d '{.spec.template.spec.containers[0].resources.requests.cpu}')" 100m cpu
  check_qty "container memory request 64Mi" "" \
    "$(jp $KZ_PROD $d '{.spec.template.spec.containers[0].resources.requests.memory}')" 64Mi bytes
  check_qty "container cpu limit 200m" "" \
    "$(jp $KZ_PROD $d '{.spec.template.spec.containers[0].resources.limits.cpu}')" 200m cpu
  check_qty "container memory limit 128Mi" "" \
    "$(jp $KZ_PROD $d '{.spec.template.spec.containers[0].resources.limits.memory}')" 128Mi bytes
  check "Service prod-hello exists" "" oc get svc prod-hello -n $KZ_PROD
  check_eq "PodDisruptionBudget prod-hello-pdb exists with minAvailable 1" "resources: - pdb.yaml  (copy pdb.yaml into the overlay)" \
    "$(jp $KZ_PROD pdb/prod-hello-pdb '{.spec.minAvailable}')" 1

  section "Labels and annotations on every resource"
  for p in deploy/prod-hello svc/prod-hello pdb/prod-hello-pdb; do
    l=$(jp $KZ_PROD "$p" "$lk"); a=$(jp $KZ_PROD "$p" '{.metadata.annotations.managed-by}')
    check_eq "$p has label app.kubernetes.io/environment=production" "labels:  - pairs:  app.kubernetes.io/environment: production" "$l" production
    check_eq "$p has annotation managed-by=kustomize-gitops" "commonAnnotations:  managed-by: kustomize-gitops" "$a" kustomize-gitops
  done
  s=$(oc get all -n "$KZ_PROD" -o name 2>/dev/null | grep -c '/hello')
  check_eq "The base was not deployed without prefix to $KZ_PROD" "apply the overlay, not the base" "$s" 0
}

mod_reset() {
  delete_project "$KZ_DEV"
  delete_project "$KZ_PROD"
  rm -rf "${KZ_DIR:?}"
}
