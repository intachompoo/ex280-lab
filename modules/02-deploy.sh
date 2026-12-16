# shellcheck shell=bash
# Deploy applications
# Source: README.md "Deploy applications" (secret as env vars, deployment -> service -> edge route)
MOD_TITLE="Deploy applications"
DEP_NS=deploy-app

mod_task() {
  render <<'EOF'
# Deploy applications

Project `deploy-app` already exists.

1. Create a secret `db-credentials` with keys `user=dbuser` and `password=dbpass123`
2. Create a deployment `webapp` from image `@IMG_HELLO@` with 2 replicas
3. Expose the secret to the container as environment variables `DB_USER` and `DB_PASSWORD`
   (values must come from the secret, not be typed in)
4. Create a service `webapp` on port 8080 for the deployment
5. Create an edge-terminated route `webapp` with hostname `webapp-deploy-app.@APPS@`
6. https://webapp-deploy-app.@APPS@ must return the "Hello, world" page
EOF
}

mod_setup() {
  new_project "$DEP_NS"
}

mod_grade() {
  local c img host
  section "Secret"
  check_eq "Secret db-credentials key user=dbuser" "oc create secret generic db-credentials --from-literal=user=dbuser --from-literal=password=dbpass123" \
    "$(jp $DEP_NS secret/db-credentials '{.data.user}' | base64 -d 2>/dev/null)" dbuser
  check_eq "Secret db-credentials key password=dbpass123" "" \
    "$(jp $DEP_NS secret/db-credentials '{.data.password}' | base64 -d 2>/dev/null)" dbpass123

  section "Deployment"
  img=$(jp $DEP_NS deploy/webapp '{.spec.template.spec.containers[0].image}')
  check "Deployment webapp uses image ${IMG_HELLO%:*}" "oc create deployment webapp --image $IMG_HELLO --replicas 2" \
    grep -q "${IMG_HELLO%:*}" <<<"$img"
  check_ge "Deployment webapp has 2 ready replicas" "oc scale deployment/webapp --replicas 2" \
    "$(jp $DEP_NS deploy/webapp '{.status.readyReplicas}')" 2
  c='{.spec.template.spec.containers[0]'
  check "DB_USER / DB_PASSWORD come from secret db-credentials" \
    "oc set env deployment/webapp --from secret/db-credentials --prefix DB_" \
    grep -q db-credentials <<<"$(jp $DEP_NS deploy/webapp "$c.env[?(@.name==\"DB_USER\")].valueFrom.secretKeyRef.name} $c.envFrom[*].secretRef.name}")"
  check_eq "DB_USER inside the pod is 'dbuser'" "" \
    "$(oc exec -n $DEP_NS deploy/webapp -- printenv DB_USER 2>/dev/null)" dbuser
  check_eq "DB_PASSWORD inside the pod is 'dbpass123'" "" \
    "$(oc exec -n $DEP_NS deploy/webapp -- printenv DB_PASSWORD 2>/dev/null)" dbpass123

  section "Service and route"
  check_eq "Service webapp listens on port 8080" "oc expose deployment/webapp --port 8080" \
    "$(jp $DEP_NS svc/webapp '{.spec.ports[0].port}')" 8080
  check "Service webapp has endpoints" "selector must match the deployment pod labels" \
    test -n "$(oc get endpointslices -n $DEP_NS -l kubernetes.io/service-name=webapp -o jsonpath='{.items[*].endpoints[*].addresses[*]}' 2>/dev/null)"
  check_eq "Route webapp is edge-terminated" "oc create route edge webapp --service webapp --hostname webapp-deploy-app.$(apps_domain)" \
    "$(jp $DEP_NS route/webapp '{.spec.tls.termination}')" edge
  host=$(jp $DEP_NS route/webapp '{.spec.host}')
  check_eq "Route webapp hostname" "" "$host" "webapp-deploy-app.$(apps_domain)"
  check_url "https://$host returns the Hello page" "" "https://$host" "Hello, world"
}

mod_reset() {
  delete_project "$DEP_NS"
}
