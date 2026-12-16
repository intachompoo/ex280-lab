# shellcheck shell=bash
# Configure application security - NetworkPolicy
# Source: Configure-application-security.md
MOD_TITLE="Network policies"
NP_NS=network-policy
NP_NS2=different-project

mod_task() {
  render <<'EOF'
# Network policies

Already deployed (image `@IMG_HELLO@`, port 8080):
- project `network-policy`: deployments `hello` and `test`, route `hello`
- project `different-project`: deployment `sample-app`

1. Look up the pod IP and service IP of `hello` and confirm that `test` and `sample-app`
   can reach it (`oc rsh` / `oc exec ... -- curl <ip>:8080`)
2. In `network-policy` create a NetworkPolicy `deny-all` that blocks all ingress traffic
   to every pod in the project. Confirm `test` and `sample-app` can no longer reach `hello`.
3. Label namespace `different-project` with `network=different-project`
4. In `network-policy` create a NetworkPolicy `allow-from-sample-app` that:
   - applies to pods labelled `deployment=hello`
   - allows ingress on TCP port 8080 only from pods labelled `deployment=sample-app`
     running in namespaces labelled `network=different-project`
5. Confirm `sample-app` reaches `hello` (pod IP and service IP) while `test` still cannot
EOF
}

mod_setup() {
  new_project "$NP_NS" || return 1
  oc new-app --name hello --image "$IMG_HELLO" -n "$NP_NS" >/dev/null || return 1
  oc new-app --name test  --image "$IMG_HELLO" -n "$NP_NS" >/dev/null || return 1
  oc expose service/hello -n "$NP_NS" >/dev/null
  new_project "$NP_NS2" || return 1
  oc new-app --name sample-app --image "$IMG_HELLO" -n "$NP_NS2" >/dev/null || return 1
  wait_deploy "$NP_NS" hello; wait_deploy "$NP_NS" test; wait_deploy "$NP_NS2" sample-app
}

mod_grade() {
  local np=networkpolicy/allow-from-sample-app pod_ip svc_ip
  section "Policies"
  check "NetworkPolicy deny-all exists" "" oc get networkpolicy deny-all -n $NP_NS
  check_eq "deny-all selects all pods (empty podSelector)" "spec.podSelector: {}" \
    "$(jp $NP_NS networkpolicy/deny-all '{.spec.podSelector.matchLabels}{.spec.podSelector.matchExpressions}')" ""
  check_eq "deny-all has no ingress rules" "" "$(jp $NP_NS networkpolicy/deny-all '{.spec.ingress}')" ""
  check_eq "Namespace different-project labelled network=different-project" \
    "oc label namespace different-project network=different-project" \
    "$(jp - ns/$NP_NS2 '{.metadata.labels.network}')" different-project
  check_eq "allow-from-sample-app applies to deployment=hello" "" \
    "$(jp $NP_NS $np '{.spec.podSelector.matchLabels.deployment}')" hello
  check_eq "allow-from-sample-app allows port 8080" "" "$(jp $NP_NS $np '{.spec.ingress[0].ports[0].port}')" 8080
  check_eq "allow-from-sample-app namespaceSelector network=different-project" "" \
    "$(jp $NP_NS $np '{.spec.ingress[0].from[0].namespaceSelector.matchLabels.network}')" different-project
  check_eq "allow-from-sample-app podSelector deployment=sample-app (same 'from' entry = AND)" \
    "namespaceSelector and podSelector must be in ONE list item" \
    "$(jp $NP_NS $np '{.spec.ingress[0].from[0].podSelector.matchLabels.deployment}')" sample-app

  section "Connectivity"
  pod_ip=$(oc get pods -n $NP_NS -l deployment=hello -o jsonpath='{.items[0].status.podIP}' 2>/dev/null)
  svc_ip=$(jp $NP_NS svc/hello '{.spec.clusterIP}')
  if [ -z "$pod_ip" ]; then fail "hello pod is running" "oc get pods -n $NP_NS"; return; fi
  check_eq "test can NOT reach hello pod" "" \
    "$(pod_http_code $NP_NS test "http://$pod_ip:8080")" "000"
  check_eq "sample-app reaches hello pod IP" "" \
    "$(pod_http_code $NP_NS2 sample-app "http://$pod_ip:8080")" 200
  check_eq "sample-app reaches hello service IP" "" \
    "$(pod_http_code $NP_NS2 sample-app "http://$svc_ip:8080")" 200
}

mod_reset() {
  delete_project "$NP_NS"
  delete_project "$NP_NS2"
}
