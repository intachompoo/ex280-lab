# shellcheck shell=bash
# Pod scheduling - taints and tolerations, nodeSelector, resource limits, service selector
# Reference: DO280 v4.14 troubleshooting labs "taint and toleration"
MOD_TITLE="Scheduling: taints, tolerations, node labels and troubleshooting"
SCH_NS=sched-lab
SCH_APPS="taint-app selector-app ssd-app mem-app"

mod_task() {
  render <<'EOF'
# Scheduling: taints, tolerations, node labels and troubleshooting

Project `sched-lab` contains four broken applications. Find out why each one does not
work (`oc get pods -o wide`, `oc get events`, `oc describe`) and fix it. Do not delete
and recreate the applications - fix what is wrong.

1. `taint-app` - the pod stays Pending. Make the pod Running.
   (The cause is on a node. You may fix it on the node or in the deployment.)
2. `selector-app` - the pod is Running but the route returns an error.
   Make `http://selector-app-sched-lab.@APPS@` return the Hello page.
3. `ssd-app` - the pod stays Pending. Make the pod Running.
   (The deployment must keep requiring nodes with the label `disktype=ssd`)
4. `mem-app` - the pod stays Pending. Make the pod Running.

5. One worker node is dedicated to batch jobs: it has the label `dedicated=batch` and the
   taint `dedicated=batch:NoSchedule`. Create deployment `batch-app` in project `sched-lab`
   (image `@IMG_HELLO@`, 1 replica) so that:
   - it is allowed to run on the tainted node (toleration)
   - it runs ONLY on nodes with the label `dedicated=batch` (nodeSelector)
   - do NOT remove the taint from the node

Useful:
  oc adm taint node NODE key=value:NoSchedule        # add a taint
  oc adm taint node NODE key=value:NoSchedule-       # remove the taint (note the trailing -)
  oc describe node NODE | grep -i taint
  oc label node NODE key=value
  oc explain pod.spec.tolerations
EOF
}

# nodes that are plain workers (not master, not infra)
sch_workers() {
  oc get nodes -l 'node-role.kubernetes.io/worker,!node-role.kubernetes.io/infra,!node-role.kubernetes.io/master' \
    -o jsonpath='{.items[*].metadata.name}' 2>/dev/null
}

# sch_app <name>: deployment with 0 replicas + service + route (pods are started after the breakage is added)
sch_app() {
  oc get deploy "$1" -n "$SCH_NS" >/dev/null 2>&1 && return 0
  oc create deployment "$1" --image "$IMG_HELLO" --replicas 0 -n "$SCH_NS" >/dev/null || return 1
  oc expose deployment "$1" --port 8080 -n "$SCH_NS" >/dev/null || return 1
  oc expose service "$1" -n "$SCH_NS" >/dev/null || return 1
}

mod_setup() {
  local nodes na nb
  # shellcheck disable=SC2207
  nodes=($(sch_workers))
  if [ "${#nodes[@]}" -lt 2 ]; then warn "This module needs at least 2 plain worker nodes (found ${#nodes[@]})"; return 1; fi
  na=${nodes[0]}; nb=${nodes[1]}
  bl_save node_taint "$na"
  bl_save node_batch "$nb"
  bl_save disktype_nodes "$(oc get nodes -l disktype -o jsonpath='{.items[*].metadata.name}' 2>/dev/null)"

  new_project "$SCH_NS" || return 1
  oc label node "$na" ex280-sched=delhi --overwrite >/dev/null || return 1
  oc adm taint node "$na" datacenter=delhi:NoSchedule --overwrite >/dev/null || return 1
  oc label node "$nb" dedicated=batch --overwrite >/dev/null || return 1
  oc adm taint node "$nb" dedicated=batch:NoSchedule --overwrite >/dev/null || return 1

  local a
  for a in $SCH_APPS; do sch_app "$a" || return 1; done

  # 1. node taint
  oc patch deployment taint-app -n "$SCH_NS" --type merge \
    -p '{"spec":{"template":{"spec":{"nodeSelector":{"ex280-sched":"delhi"}}}}}' >/dev/null || return 1
  # 2. wrong service selector
  oc patch service selector-app -n "$SCH_NS" --type merge \
    -p '{"spec":{"selector":{"app":"selector-app-wrong"}}}' >/dev/null || return 1
  # 3. nodeSelector that no node matches
  oc patch deployment ssd-app -n "$SCH_NS" --type merge \
    -p '{"spec":{"template":{"spec":{"nodeSelector":{"disktype":"ssd"}}}}}' >/dev/null || return 1
  # 4. resources that no node can satisfy
  oc set resources deployment/mem-app --limits=cpu=2,memory=64Gi -n "$SCH_NS" >/dev/null || return 1

  for a in $SCH_APPS; do oc scale deployment/"$a" --replicas 1 -n "$SCH_NS" >/dev/null; done
  info "Pods taint-app, ssd-app and mem-app are expected to stay Pending"
  info "Tainted nodes: $na (datacenter=delhi), $nb (dedicated=batch)"
}

mod_grade() {
  local apps nb host pod node
  apps=$(apps_domain)
  nb=$(bl_get node_batch)

  section "1. taint-app"
  check_ge "taint-app has a Running pod" "oc describe pod -n $SCH_NS | grep -i taint ; then remove the taint or add a toleration" \
    "$(jp $SCH_NS deploy/taint-app '{.status.readyReplicas}')" 1

  section "2. selector-app"
  check "Service selector-app has endpoints" "oc get endpoints selector-app -n $SCH_NS ; compare the selector with the pod labels" \
    test -n "$(jp $SCH_NS endpoints/selector-app '{.subsets[0].addresses[0].ip}')"
  host=$(jp $SCH_NS route/selector-app '{.spec.host}')
  check_url "http://$host returns the Hello page" "" "http://$host" "Hello, world"

  section "3. ssd-app"
  check_eq "ssd-app still requires disktype=ssd" "do not remove the nodeSelector - label a node instead" \
    "$(jp $SCH_NS deploy/ssd-app '{.spec.template.spec.nodeSelector.disktype}')" ssd
  check_ge "ssd-app has a Running pod" "oc label node NODE disktype=ssd" \
    "$(jp $SCH_NS deploy/ssd-app '{.status.readyReplicas}')" 1

  section "4. mem-app"
  check_ge "mem-app has a Running pod" "oc set resources deployment/mem-app --limits=cpu=200m,memory=128Mi" \
    "$(jp $SCH_NS deploy/mem-app '{.status.readyReplicas}')" 1

  section "5. Tolerations"
  check_eq "Node $nb still has the taint dedicated=batch" "do not remove the taint from the node" \
    "$(jp - node/"$nb" '{.spec.taints[?(@.key=="dedicated")].value}')" batch
  check "Deployment batch-app exists" "oc create deployment batch-app --image $IMG_HELLO -n $SCH_NS" \
    oc get deploy batch-app -n "$SCH_NS"
  check_eq "batch-app tolerates dedicated=batch" "oc edit deployment batch-app  (spec.template.spec.tolerations)" \
    "$(jp $SCH_NS deploy/batch-app '{.spec.template.spec.tolerations[?(@.key=="dedicated")].value}')" batch
  check_eq "batch-app nodeSelector dedicated=batch" "oc edit deployment batch-app  (spec.template.spec.nodeSelector)" \
    "$(jp $SCH_NS deploy/batch-app '{.spec.template.spec.nodeSelector.dedicated}')" batch
  check_ge "batch-app has a Running pod" "" "$(jp $SCH_NS deploy/batch-app '{.status.readyReplicas}')" 1
  pod=$(oc get pods -n "$SCH_NS" -l app=batch-app --field-selector=status.phase=Running \
    -o jsonpath='{.items[0].metadata.name}' 2>/dev/null)
  node=""; [ -n "$pod" ] && node=$(jp $SCH_NS "pod/$pod" '{.spec.nodeName}')
  check_eq "batch-app pod runs on the batch node" "" "$node" "$nb"
}

mod_reset() {
  local n
  delete_project "$SCH_NS"
  # remove only what this module adds: labels/taints on the nodes it marked
  for n in $(oc get nodes -l ex280-sched -o jsonpath='{.items[*].metadata.name}' 2>/dev/null) "$(bl_get node_taint)"; do
    [ -n "$n" ] || continue
    oc adm taint node "$n" datacenter=delhi:NoSchedule- >/dev/null 2>&1
    oc label node "$n" ex280-sched- >/dev/null 2>&1
  done
  for n in $(oc get nodes -l dedicated=batch -o jsonpath='{.items[*].metadata.name}' 2>/dev/null) "$(bl_get node_batch)"; do
    [ -n "$n" ] || continue
    oc adm taint node "$n" dedicated=batch:NoSchedule- >/dev/null 2>&1
    oc label node "$n" dedicated- >/dev/null 2>&1
  done
  # disktype=ssd label: remove it from nodes that did not have it before setup
  for n in $(oc get nodes -l disktype=ssd -o jsonpath='{.items[*].metadata.name}' 2>/dev/null); do
    in_list "$n" "$(bl_get disktype_nodes)" || oc label node "$n" disktype- >/dev/null 2>&1
  done
  info "Removed lab taints and node labels"
}
