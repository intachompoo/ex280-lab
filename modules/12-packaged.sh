# shellcheck shell=bash
# Deploy packaged applications: OpenShift templates and Helm charts
MOD_TITLE="Packaged applications: Template and Helm"
PK_TPL=tpl-lab
PK_REPO=helm-repo
PK_DEV=helm-dev
PK_PROD=helm-prod
PK_DIR="$WORKDIR/helm"

mod_task() {
  render <<'EOF'
# Deploy packaged applications

## Part 1 - OpenShift template
Project `tpl-lab` contains the template `webapp-template`.

1. List the parameters of the template
2. Create the application `shop` from the template in `tpl-lab`:
   - `APP_NAME=shop`, `REPLICAS=2`
   - `HOSTNAME=shop-tpl-lab.@APPS@`
   - leave the other parameters at their defaults
3. Deployment `shop` must have 2 ready pods, and the route `shop` must serve the Hello page

## Part 2 - Helm chart
A chart repository runs at `http://helm-repo-helm-repo.@APPS@` and publishes the chart `hello`
(versions 0.1.0 and 0.2.0). The chart's default image repository is a placeholder, so you must
set the image in your values files:
image repository `@IMG_REPO@`, tag `latest`.

Projects `helm-dev` and `helm-prod` already exist. Work directory: `@WORKDIR@/helm`

4. Add the Helm repository with the name `classroom` and list all versions of `classroom/hello`
5. Install version **0.1.0** of the chart as release `hello-dev` in project `helm-dev`,
   with a values file `dev-values.yaml` that sets the image and `route.host=hello-dev.@APPS@`
   (1 replica)
6. Install version **0.1.0** as release `hello-prod` in project `helm-prod`,
   with a values file `prod-values.yaml` that sets the image, `route.host=hello-prod.@APPS@`
   and `replicaCount=3`
7. Upgrade the release `hello-prod` to version **0.2.0** and keep your values.
   The 0.2.0 deployment sets the environment variable `APP_VERSION`
8. Both applications must answer on their routes. `helm history hello-prod -n helm-prod` shows two revisions
EOF
}

# ---- template --------------------------------------------------------------
pk_template() {
  oc apply -n "$PK_TPL" -f - >/dev/null <<EOF
apiVersion: template.openshift.io/v1
kind: Template
metadata:
  name: webapp-template
  annotations:
    description: A small web application with a service and a route
parameters:
- name: APP_NAME
  description: Name of the application
  required: true
- name: REPLICAS
  description: Number of replicas
  value: "1"
- name: HOSTNAME
  description: Host name of the route
  required: true
- name: IMAGE
  description: Container image
  value: $IMG_HELLO
objects:
- apiVersion: apps/v1
  kind: Deployment
  metadata:
    name: \${APP_NAME}
    labels:
      app: \${APP_NAME}
  spec:
    replicas: \${{REPLICAS}}
    selector:
      matchLabels:
        app: \${APP_NAME}
    template:
      metadata:
        labels:
          app: \${APP_NAME}
      spec:
        containers:
        - name: web
          image: \${IMAGE}
          ports:
          - containerPort: 8080
- apiVersion: v1
  kind: Service
  metadata:
    name: \${APP_NAME}
    labels:
      app: \${APP_NAME}
  spec:
    selector:
      app: \${APP_NAME}
    ports:
    - port: 8080
      targetPort: 8080
- apiVersion: route.openshift.io/v1
  kind: Route
  metadata:
    name: \${APP_NAME}
    labels:
      app: \${APP_NAME}
  spec:
    host: \${HOSTNAME}
    to:
      kind: Service
      name: \${APP_NAME}
    port:
      targetPort: 8080
EOF
}

# ---- helm chart repository -------------------------------------------------
# pk_chart <dir> <version> <with-env: yes|no>
pk_chart() {
  local d="$1" v="$2" env="$3"
  mkdir -p "$d/hello/templates"
  cat > "$d/hello/Chart.yaml" <<EOF
apiVersion: v2
name: hello
description: Hello web application for the EX280 practice lab
type: application
version: $v
appVersion: "1.0"
EOF
  cat > "$d/hello/values.yaml" <<'EOF'
replicaCount: 1
image:
  repository: registry.invalid/hello
  tag: latest
route:
  host: ""
EOF
  {
    cat <<'EOF'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: {{ .Release.Name }}
  labels:
    app: {{ .Release.Name }}
    helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version }}
spec:
  replicas: {{ .Values.replicaCount }}
  selector:
    matchLabels:
      app: {{ .Release.Name }}
  template:
    metadata:
      labels:
        app: {{ .Release.Name }}
    spec:
      containers:
      - name: hello
        image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
        ports:
        - containerPort: 8080
EOF
    if [ "$env" = yes ]; then
      cat <<'EOF'
        env:
        - name: APP_VERSION
          value: {{ .Chart.Version | quote }}
EOF
    fi
  } > "$d/hello/templates/deployment.yaml"
  cat > "$d/hello/templates/service.yaml" <<'EOF'
apiVersion: v1
kind: Service
metadata:
  name: {{ .Release.Name }}
  labels:
    app: {{ .Release.Name }}
spec:
  selector:
    app: {{ .Release.Name }}
  ports:
  - port: 8080
    targetPort: 8080
EOF
  cat > "$d/hello/templates/route.yaml" <<'EOF'
{{- if .Values.route.host }}
apiVersion: route.openshift.io/v1
kind: Route
metadata:
  name: {{ .Release.Name }}
  labels:
    app: {{ .Release.Name }}
spec:
  host: {{ .Values.route.host }}
  to:
    kind: Service
    name: {{ .Release.Name }}
  port:
    targetPort: 8080
{{- end }}
EOF
  helm package "$d/hello" --destination "$d/repo" >/dev/null
}

pk_repo() {
  local host="helm-repo-$PK_REPO.$(apps_domain)" w="$MSTATE/chart"
  rm -rf "$w"; mkdir -p "$w/repo"
  pk_chart "$w/v1" 0.1.0 no && cp "$w"/v1/repo/*.tgz "$w/repo/" || return 1
  pk_chart "$w/v2" 0.2.0 yes && cp "$w"/v2/repo/*.tgz "$w/repo/" || return 1
  helm repo index "$w/repo" --url "http://$host" >/dev/null || return 1
  oc create configmap helm-repo-files --from-file="$w/repo" -n "$PK_REPO" >/dev/null || return 1
  oc apply -n "$PK_REPO" -f - >/dev/null <<EOF
apiVersion: apps/v1
kind: Deployment
metadata:
  name: helm-repo
  labels:
    app: helm-repo
spec:
  replicas: 1
  selector:
    matchLabels:
      app: helm-repo
  template:
    metadata:
      labels:
        app: helm-repo
    spec:
      containers:
      - name: nginx
        image: $IMG_NGINX_UNPRIV
        ports:
        - containerPort: 8080
        volumeMounts:
        - name: charts
          mountPath: /usr/share/nginx/html
      volumes:
      - name: charts
        configMap:
          name: helm-repo-files
EOF
  oc expose deployment/helm-repo --port 8080 -n "$PK_REPO" >/dev/null || return 1
  oc expose service/helm-repo -n "$PK_REPO" >/dev/null || return 1
}

mod_setup() {
  local i
  if ! command -v helm >/dev/null 2>&1; then
    warn "'helm' not found in PATH - install Helm 3/4 (https://helm.sh/docs/intro/install/) and retry"; return 1
  fi
  bl_save had_repo "$(helm repo list 2>/dev/null | awk 'NR>1 && $1=="classroom" {print "yes"}')"
  new_project "$PK_TPL" || return 1
  new_project "$PK_REPO" || return 1
  new_project "$PK_DEV" || return 1
  new_project "$PK_PROD" || return 1
  pk_template || return 1
  pk_repo || return 1
  rm -rf "${PK_DIR:?}"; mkdir -p "$PK_DIR"
  wait_deploy "$PK_REPO" helm-repo
  for i in $(seq 1 20); do
    curl -s -m 5 "http://helm-repo-$PK_REPO.$(apps_domain)/index.yaml" 2>/dev/null | grep -q 'name: hello' && break; sleep 3
  done
}

mod_grade() {
  local apps host pr d
  apps=$(apps_domain)

  section "Template"
  check "Template webapp-template still exists in $PK_TPL" "do not delete the template" oc get template webapp-template -n $PK_TPL
  check_eq "Deployment shop has 2 replicas" "oc new-app --template=webapp-template -p APP_NAME=shop -p REPLICAS=2 -p HOSTNAME=shop-tpl-lab.$apps -n $PK_TPL" \
    "$(jp $PK_TPL deploy/shop '{.spec.replicas}')" 2
  check_ge "Deployment shop has 2 ready pods" "" "$(jp $PK_TPL deploy/shop '{.status.readyReplicas}')" 2
  check_eq "Service shop exists" "" "$(jp $PK_TPL svc/shop '{.spec.ports[0].port}')" 8080
  check_eq "Route shop host is shop-tpl-lab.$apps" "-p HOSTNAME=shop-tpl-lab.$apps" "$(jp $PK_TPL route/shop '{.spec.host}')" "shop-tpl-lab.$apps"
  check_url "http://shop-tpl-lab.$apps serves the Hello page" "" "http://shop-tpl-lab.$apps" "Hello"

  section "Helm repository"
  check "Helm repository 'classroom' is configured for this user" "helm repo add classroom http://helm-repo-$PK_REPO.$apps" \
    bash -c "helm repo list 2>/dev/null | awk 'NR>1 && \$1==\"classroom\" {f=1} END{exit !f}'"
  check "Repository URL points to http://helm-repo-$PK_REPO.$apps" "" \
    bash -c "helm repo list 2>/dev/null | awk '\$1==\"classroom\"' | grep -q 'helm-repo-$PK_REPO.$apps'"

  section "Release hello-dev"
  d=deploy/hello-dev
  check "Helm release hello-dev is deployed in $PK_DEV" "helm install hello-dev classroom/hello --version 0.1.0 -f dev-values.yaml -n $PK_DEV" \
    oc get secret -n $PK_DEV -l owner=helm,name=hello-dev,status=deployed
  check_eq "hello-dev uses chart hello-0.1.0" "--version 0.1.0" "$(jp $PK_DEV $d '{.metadata.labels.helm\.sh/chart}')" hello-0.1.0
  check_eq "hello-dev has image from your values file" "image.repository / image.tag in dev-values.yaml" \
    "$(jp $PK_DEV $d '{.spec.template.spec.containers[0].image}')" "$IMG_HELLO"
  check_ge "hello-dev has 1 ready pod" "" "$(jp $PK_DEV $d '{.status.readyReplicas}')" 1
  host=$(jp $PK_DEV route/hello-dev '{.spec.host}')
  check_eq "Route hello-dev host" "route.host: hello-dev.$apps" "$host" "hello-dev.$apps"
  check_url "http://hello-dev.$apps serves the Hello page" "" "http://hello-dev.$apps" "Hello"

  section "Release hello-prod"
  d=deploy/hello-prod
  check "Helm release hello-prod is deployed in $PK_PROD" "helm install hello-prod classroom/hello --version 0.1.0 -f prod-values.yaml -n $PK_PROD" \
    oc get secret -n $PK_PROD -l owner=helm,name=hello-prod,status=deployed
  check_eq "hello-prod was upgraded to chart hello-0.2.0" "helm upgrade hello-prod classroom/hello --version 0.2.0 -f prod-values.yaml -n $PK_PROD" \
    "$(jp $PK_PROD $d '{.metadata.labels.helm\.sh/chart}')" hello-0.2.0
  pr=$(oc get secret -n $PK_PROD -l owner=helm,name=hello-prod -o name 2>/dev/null | wc -l)
  check_ge "hello-prod has at least 2 revisions (installed, then upgraded)" "install 0.1.0 first, then helm upgrade" "$pr" 2
  check_eq "hello-prod has 3 replicas" "replicaCount: 3 in prod-values.yaml (keep the values on upgrade)" "$(jp $PK_PROD $d '{.spec.replicas}')" 3
  check_ge "hello-prod has 3 ready pods" "" "$(jp $PK_PROD $d '{.status.readyReplicas}')" 3
  check_eq "hello-prod sets APP_VERSION=0.2.0 (new chart version is running)" "" \
    "$(jp $PK_PROD $d '{.spec.template.spec.containers[0].env[?(@.name=="APP_VERSION")].value}')" 0.2.0
  check_eq "hello-prod has image from your values file" "" "$(jp $PK_PROD $d '{.spec.template.spec.containers[0].image}')" "$IMG_HELLO"
  check_eq "Route hello-prod host" "route.host: hello-prod.$apps" "$(jp $PK_PROD route/hello-prod '{.spec.host}')" "hello-prod.$apps"
  check_url "http://hello-prod.$apps serves the Hello page" "" "http://hello-prod.$apps" "Hello"
}

mod_reset() {
  delete_project "$PK_TPL"
  delete_project "$PK_REPO"
  delete_project "$PK_DEV"
  delete_project "$PK_PROD"
  rm -rf "${PK_DIR:?}"
  if [ "$(bl_get had_repo)" != yes ] && command -v helm >/dev/null 2>&1; then
    helm repo remove classroom >/dev/null 2>&1 && info "Removed Helm repository 'classroom'"
  fi
}
