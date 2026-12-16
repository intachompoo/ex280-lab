# shellcheck shell=bash
# Manage Kubernetes operators with the Operator Lifecycle Manager (OLM)
MOD_TITLE="Operators: install with OLM"
OP_NS=descheduler-lab
OP_PKG=cluster-kube-descheduler-operator
OP_DIR="$WORKDIR/operators"

mod_task() {
  render <<'EOF'
# Install an operator with the Operator Lifecycle Manager

Project `descheduler-lab` already exists. Work directory: `@WORKDIR@/operators`

The package to install is `cluster-kube-descheduler-operator` (Red Hat Operators catalog).

1. Inspect the package with the CLI (`oc get packagemanifest`, `oc describe packagemanifest ...`).
   Write the **default channel** and the **catalog source** into the file
   `@WORKDIR@/operators/answers.txt`, one per line, in this form:
   ```
   channel=<default channel>
   catalog=<catalog source name>
   ```
2. The operator supports the install modes OwnNamespace and SingleNamespace only.
   Create an OperatorGroup named `descheduler-og` in `descheduler-lab` that targets only that namespace
3. Subscribe to the package from the `stable` channel with a Subscription named
   `cluster-kube-descheduler-operator`:
   - catalog source from step 1, in the namespace `openshift-marketplace`
   - **manual** install plan approval
4. Approve the InstallPlan that OLM creates
5. Wait until the ClusterServiceVersion is `Succeeded` and the operator pod is `Running`
EOF
}

mod_setup() {
  local src
  src=$(oc get packagemanifest "$OP_PKG" -o jsonpath='{.status.catalogSource}' 2>/dev/null)
  if [ -z "$src" ]; then
    warn "Package $OP_PKG not found in any catalog (oc get packagemanifest | grep descheduler)."
    warn "Check that the Red Hat Operators catalog is enabled and healthy: oc get catalogsource -n openshift-marketplace"
    return 1
  fi
  if oc get subscription -A -o jsonpath='{range .items[*]}{.spec.name}{"\n"}{end}' 2>/dev/null | grep -qx "$OP_PKG"; then
    warn "$OP_PKG is already installed on this cluster - uninstall it first"; return 1
  fi
  bl_save crds "$(oc get crd -o name 2>/dev/null | tr '\n' ' ')"
  new_project "$OP_NS" || return 1
  rm -rf "${OP_DIR:?}"; mkdir -p "$OP_DIR"
}

mod_grade() {
  local def src csv csvn phase ip
  def=$(jp - "packagemanifest/$OP_PKG" '{.status.defaultChannel}')
  src=$(jp - "packagemanifest/$OP_PKG" '{.status.catalogSource}')

  section "Package inspection"
  check "answers.txt has channel=$def" "oc describe packagemanifest $OP_PKG | grep -i channel" \
    grep -qx "channel=$def" "$OP_DIR/answers.txt"
  check "answers.txt has catalog=$src" "oc get packagemanifest $OP_PKG -o jsonpath='{.status.catalogSource}'" \
    grep -qx "catalog=$src" "$OP_DIR/answers.txt"

  section "OperatorGroup"
  check "OperatorGroup descheduler-og exists in $OP_NS" "oc create -f og.yaml -n $OP_NS" oc get operatorgroup descheduler-og -n $OP_NS
  check_eq "OperatorGroup targets only $OP_NS" "spec.targetNamespaces: [$OP_NS]" \
    "$(jp $OP_NS operatorgroup/descheduler-og '{.spec.targetNamespaces[*]}')" "$OP_NS"

  section "Subscription"
  check "Subscription $OP_PKG exists in $OP_NS" "oc create -f sub.yaml -n $OP_NS" oc get subscription $OP_PKG -n $OP_NS
  check_eq "Subscription package is $OP_PKG" "spec.name" "$(jp $OP_NS subscription/$OP_PKG '{.spec.name}')" "$OP_PKG"
  check_eq "Subscription channel is stable" "spec.channel: stable" "$(jp $OP_NS subscription/$OP_PKG '{.spec.channel}')" stable
  check_eq "Subscription catalog source is $src" "spec.source" "$(jp $OP_NS subscription/$OP_PKG '{.spec.source}')" "$src"
  check_eq "Subscription sourceNamespace is openshift-marketplace" "spec.sourceNamespace" \
    "$(jp $OP_NS subscription/$OP_PKG '{.spec.sourceNamespace}')" openshift-marketplace
  check_eq "Subscription uses manual approval" "spec.installPlanApproval: Manual" \
    "$(jp $OP_NS subscription/$OP_PKG '{.spec.installPlanApproval}')" Manual

  section "Installation"
  ip=$(oc get installplan -n $OP_NS -o jsonpath='{.items[*].spec.approved}' 2>/dev/null)
  check "An InstallPlan was approved" "oc patch installplan <name> -n $OP_NS --type merge -p '{\"spec\":{\"approved\":true}}'" in_list true "$ip"
  csvn=$(jp $OP_NS subscription/$OP_PKG '{.status.installedCSV}')
  check "Subscription reports an installed CSV" "oc get csv -n $OP_NS" test -n "$csvn"
  phase=""; [ -n "$csvn" ] && phase=$(jp $OP_NS "csv/$csvn" '{.status.phase}')
  check_eq "ClusterServiceVersion is Succeeded" "oc get csv -n $OP_NS" "$phase" Succeeded
  check "Operator pod is Running in $OP_NS" "oc get pods -n $OP_NS" \
    bash -c "oc get pods -n $OP_NS --no-headers 2>/dev/null | grep -i descheduler | grep -q Running"
}

mod_reset() {
  local c old
  oc delete subscription "$OP_PKG" -n "$OP_NS" --ignore-not-found >/dev/null 2>&1
  oc delete csv -n "$OP_NS" --all --ignore-not-found >/dev/null 2>&1
  oc delete operatorgroup -n "$OP_NS" --all --ignore-not-found >/dev/null 2>&1
  delete_project "$OP_NS"
  if bl_has crds; then
    old=$(bl_get crds)
    for c in $(oc get crd -o name 2>/dev/null | grep -i deschedul); do
      in_list "$c" "$old" || { oc delete "$c" --ignore-not-found >/dev/null 2>&1 && info "Deleted $c (installed by the operator)"; }
    done
  fi
  rm -rf "${OP_DIR:?}"
}
