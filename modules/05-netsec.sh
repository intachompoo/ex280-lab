# shellcheck shell=bash
# Configure network security: service account + SCC, edge route, passthrough route
# Source: Configure-service-account-edge-passthoguh-routes.md
MOD_TITLE="Service account/SCC, edge and passthrough routes"
SEC_NS=appsec-scc

mod_task() {
  render <<'EOF'
# Service account / SCC and secure routes

Project `appsec-scc` contains:
- deployment `nginx` (image runs as root, currently in CrashLoopBackOff)
- deployment `nginx-tls` (serves HTTPS on port 8443, currently failing: it expects a TLS
  certificate and key at `/etc/nginx/tls/tls.crt` and `/etc/nginx/tls/tls.key`)

Certificates are in `@WORKDIR@/certs` (CA: `ex280-CA.pem`).

## Service account and SCC
1. Create service account `nginx-sa` in `appsec-scc`
2. Allow `nginx-sa` to use the `anyuid` SCC
3. Run deployment `nginx` with service account `nginx-sa` - the pod must be Running
4. Expose service `nginx` with a plain HTTP route named `nginx`

## Edge route
5. Create an edge route `nginx-https` for service `nginx` with hostname
   `nginx-https.@APPS@`, using `nginx-https.crt` / `nginx-https.key`

## Passthrough route
6. Create a TLS secret `nginx-tls-certs` from `nginx-tls.crt` / `nginx-tls.key`
7. Mount the secret into deployment `nginx-tls` at `/etc/nginx/tls` - the pod must be Running
8. Create a passthrough route `nginx-tls` for service `nginx-tls` with hostname
   `nginx-tls.@APPS@`
9. Verify: `curl --cacert @WORKDIR@/certs/ex280-CA.pem https://nginx-tls.@APPS@`
EOF
}

gen_certs() {
  local d="$WORKDIR/certs" apps h fqdn
  apps=$(apps_domain)
  command -v openssl >/dev/null 2>&1 || { warn "openssl is required"; return 1; }
  rm -rf "$d"; mkdir -p "$d"
  openssl req -x509 -newkey rsa:2048 -nodes -sha256 -days 365 \
    -keyout "$d/ex280-CA.key" -out "$d/ex280-CA.pem" -subj "/O=EX280 Lab/CN=EX280 Lab CA" >/dev/null 2>&1 || return 1
  for h in nginx-https nginx-tls; do
    fqdn="$h.$apps"
    openssl req -newkey rsa:2048 -nodes -keyout "$d/$h.key" -out "$d/$h.csr" \
      -subj "/O=EX280 Lab/CN=$fqdn" >/dev/null 2>&1 || return 1
    printf 'subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\n' "$fqdn" > "$d/$h.ext"
    openssl x509 -req -in "$d/$h.csr" -CA "$d/ex280-CA.pem" -CAkey "$d/ex280-CA.key" -CAcreateserial \
      -out "$d/$h.crt" -days 365 -sha256 -extfile "$d/$h.ext" >/dev/null 2>&1 || return 1
    rm -f "$d/$h.csr" "$d/$h.ext"
  done
  rm -f "$d/ex280-CA.srl"
}

mod_setup() {
  gen_certs || { warn "Certificate generation failed"; return 1; }
  new_project "$SEC_NS" || return 1
  oc new-app --name nginx --image "$IMG_NGINX" -n "$SEC_NS" >/dev/null || return 1

  cat > "$MSTATE/default.conf" <<'CONF'
server {
    listen 8443 ssl;
    ssl_certificate     /etc/nginx/tls/tls.crt;
    ssl_certificate_key /etc/nginx/tls/tls.key;
    location / {
        default_type text/plain;
        return 200 "Hello from nginx-tls (passthrough)\n";
    }
}
CONF
  oc create configmap nginx-tls-conf -n "$SEC_NS" --from-file=default.conf="$MSTATE/default.conf" >/dev/null || return 1
  sed "s|@IMG@|$IMG_NGINX_UNPRIV|" <<'YAML' | oc apply -n "$SEC_NS" -f - >/dev/null || return 1
apiVersion: apps/v1
kind: Deployment
metadata:
  name: nginx-tls
  labels:
    app: nginx-tls
spec:
  replicas: 1
  selector:
    matchLabels:
      deployment: nginx-tls
  template:
    metadata:
      labels:
        app: nginx-tls
        deployment: nginx-tls
    spec:
      containers:
      - name: nginx-tls
        image: @IMG@
        ports:
        - containerPort: 8443
          protocol: TCP
        volumeMounts:
        - name: conf
          mountPath: /etc/nginx/conf.d
      volumes:
      - name: conf
        configMap:
          name: nginx-tls-conf
---
apiVersion: v1
kind: Service
metadata:
  name: nginx-tls
spec:
  selector:
    deployment: nginx-tls
  ports:
  - name: https
    port: 8443
    targetPort: 8443
YAML
  info "Certificates written to $WORKDIR/certs"
  info "deployment/nginx and deployment/nginx-tls are expected to be failing now"
}

mod_grade() {
  local apps scc host d="$WORKDIR/certs"
  apps=$(apps_domain)
  section "Service account and SCC"
  check "ServiceAccount nginx-sa exists" "oc create sa nginx-sa -n $SEC_NS" oc get sa nginx-sa -n $SEC_NS
  check_eq "deployment/nginx uses service account nginx-sa" "oc set serviceaccount deployment/nginx nginx-sa" \
    "$(jp $SEC_NS deploy/nginx '{.spec.template.spec.serviceAccountName}')" nginx-sa
  scc=$(oc get pods -n $SEC_NS -l deployment=nginx -o jsonpath='{range .items[*]}{.metadata.annotations.openshift\.io/scc}{" "}{end}' 2>/dev/null)
  check "nginx pod is admitted with SCC anyuid" "oc adm policy add-scc-to-user anyuid -z nginx-sa -n $SEC_NS" in_list anyuid "$scc"
  check_ge "deployment/nginx is ready" "" "$(jp $SEC_NS deploy/nginx '{.status.readyReplicas}')" 1
  check_eq "Route nginx points to service nginx" "oc expose service/nginx" "$(jp $SEC_NS route/nginx '{.spec.to.name}')" nginx
  check_eq "Route nginx is plain HTTP (no TLS)" "oc expose service/nginx" \
    "$(jp $SEC_NS route/nginx '{.metadata.name}:{.spec.tls.termination}')" "nginx:"
  host=$(jp $SEC_NS route/nginx '{.spec.host}')
  check_url "http://$host serves the nginx welcome page" "" "http://$host" "Welcome to nginx"

  section "Edge route"
  check_eq "Route nginx-https is edge" \
    "oc create route edge nginx-https --service nginx --hostname nginx-https.$apps --cert $d/nginx-https.crt --key $d/nginx-https.key" \
    "$(jp $SEC_NS route/nginx-https '{.spec.tls.termination}')" edge
  check_eq "Route nginx-https hostname" "" "$(jp $SEC_NS route/nginx-https '{.spec.host}')" "nginx-https.$apps"
  check_eq "Route nginx-https targets service nginx" "" "$(jp $SEC_NS route/nginx-https '{.spec.to.name}')" nginx
  check "Route nginx-https uses certificate nginx-https.crt" "" \
    grep -qF "$(sed -n 2p "$d/nginx-https.crt" 2>/dev/null)" <<<"$(jp $SEC_NS route/nginx-https '{.spec.tls.certificate}')"
  check "Route nginx-https has the private key" "" test -n "$(jp $SEC_NS route/nginx-https '{.spec.tls.key}')"
  check_url "https://nginx-https.$apps serves nginx" "" "https://nginx-https.$apps" "Welcome to nginx"

  section "Passthrough route"
  check_eq "Secret nginx-tls-certs is type kubernetes.io/tls" \
    "oc create secret tls nginx-tls-certs --cert $d/nginx-tls.crt --key $d/nginx-tls.key" \
    "$(jp $SEC_NS secret/nginx-tls-certs '{.type}')" kubernetes.io/tls
  local vol mp
  vol=$(jp $SEC_NS deploy/nginx-tls '{.spec.template.spec.volumes[?(@.secret.secretName=="nginx-tls-certs")].name}')
  mp=""; [ -n "$vol" ] && mp=$(jp $SEC_NS deploy/nginx-tls "{.spec.template.spec.containers[0].volumeMounts[?(@.name==\"$vol\")].mountPath}")
  check_eq "Secret mounted in nginx-tls at /etc/nginx/tls" \
    "oc set volume deployment/nginx-tls --add --type secret --secret-name nginx-tls-certs --mount-path /etc/nginx/tls" \
    "$mp" /etc/nginx/tls
  check_ge "deployment/nginx-tls is ready" "" "$(jp $SEC_NS deploy/nginx-tls '{.status.readyReplicas}')" 1
  check_eq "Route nginx-tls is passthrough" \
    "oc create route passthrough nginx-tls --service nginx-tls --hostname nginx-tls.$apps" \
    "$(jp $SEC_NS route/nginx-tls '{.spec.tls.termination}')" passthrough
  check_eq "Route nginx-tls hostname" "" "$(jp $SEC_NS route/nginx-tls '{.spec.host}')" "nginx-tls.$apps"
  check_url "https://nginx-tls.$apps answers from the pod" "" "https://nginx-tls.$apps" "nginx-tls"
}

mod_reset() {
  oc adm policy remove-scc-from-user anyuid -z nginx-sa -n "$SEC_NS" >/dev/null 2>&1
  delete_project "$SEC_NS"
  rm -rf "$WORKDIR/certs"
}
