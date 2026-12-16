# shellcheck shell=bash
# Quotas - resource limits - scale - autoscale
# Source: Quotas-Resource-Limits-Scale-Autoscale.md
MOD_TITLE="Quotas, resource limits, scale and autoscale"
Q_NS=limits-scale

mod_task() {
  render <<'EOF'
# Quotas, resource limits, scale and autoscale

Project `limits-scale` runs deployment `hello`.

1. Scale deployment `hello` to 2 pods
2. Set resources on deployment `hello`:
   - request: cpu 100m, memory 20Mi
   - limit:   cpu 200m, memory 100Mi
3. Create a HorizontalPodAutoscaler `hello` for the deployment: minimum 2 pods,
   maximum 4 pods, scale when average CPU utilisation is over 75%
4. Create a ResourceQuota `project-quota` in the project: cpu `3`, memory `1G`, configmaps `2`
5. All `hello` pods must still be running
EOF
}

mod_setup() {
  new_project "$Q_NS" || return 1
  oc new-app --name hello --image "$IMG_HELLO" -n "$Q_NS" >/dev/null || return 1
  wait_deploy "$Q_NS" hello
}

mod_grade() {
  local r='{.spec.template.spec.containers[0].resources' d=deploy/hello cpu mem
  local hint="oc set resources deployment/hello --requests=cpu=100m,memory=20Mi --limits=cpu=200m,memory=100Mi"
  section "Scale and resources"
  check_ge "hello has at least 2 ready pods" "oc scale deployment/hello --replicas 2" "$(jp $Q_NS $d '{.status.readyReplicas}')" 2
  check_qty "cpu request 100m" "$hint" "$(jp $Q_NS $d "$r.requests.cpu}")" 100m cpu
  check_qty "memory request 20Mi" "" "$(jp $Q_NS $d "$r.requests.memory}")" 20Mi bytes
  check_qty "cpu limit 200m" "" "$(jp $Q_NS $d "$r.limits.cpu}")" 200m cpu
  check_qty "memory limit 100Mi" "" "$(jp $Q_NS $d "$r.limits.memory}")" 100Mi bytes

  section "Autoscaler"
  check_eq "HPA hello targets deployment hello" "oc autoscale deployment/hello --min 2 --max 4 --cpu-percent 75" \
    "$(jp $Q_NS hpa/hello '{.spec.scaleTargetRef.kind}/{.spec.scaleTargetRef.name}')" Deployment/hello
  check_eq "HPA minReplicas 2" "" "$(jp $Q_NS hpa/hello '{.spec.minReplicas}')" 2
  check_eq "HPA maxReplicas 4" "" "$(jp $Q_NS hpa/hello '{.spec.maxReplicas}')" 4
  check_eq "HPA CPU target 75%" "" \
    "$(jp $Q_NS hpa/hello '{.spec.metrics[?(@.resource.name=="cpu")].resource.target.averageUtilization}')" 75

  section "Quota"
  cpu=$(jp $Q_NS resourcequota/project-quota '{.spec.hard.cpu}')
  [ -z "$cpu" ] && cpu=$(jp $Q_NS resourcequota/project-quota '{.spec.hard.requests\.cpu}')
  mem=$(jp $Q_NS resourcequota/project-quota '{.spec.hard.memory}')
  [ -z "$mem" ] && mem=$(jp $Q_NS resourcequota/project-quota '{.spec.hard.requests\.memory}')
  check_qty "Quota project-quota cpu = 3" "oc create quota project-quota --hard=cpu=3,memory=1G,configmaps=2" "$cpu" 3 cpu
  check_qty "Quota project-quota memory = 1G" "1G (10^9) is not 1Gi (2^30)" "$mem" 1G bytes
  check_eq "Quota project-quota configmaps = 2" "" "$(jp $Q_NS resourcequota/project-quota '{.spec.hard.configmaps}')" 2
}

mod_reset() {
  delete_project "$Q_NS"
}
