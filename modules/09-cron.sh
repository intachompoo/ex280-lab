# shellcheck shell=bash
# Cron jobs in OpenShift
# Source: cron-jobs-in-OpenShift.md
MOD_TITLE="Cron jobs"
CR_NS=cron-test

mod_task() {
  render <<'EOF'
# Cron jobs

Project `cron-test` already exists.

1. Create a cron job `say-hello` in project `cron-test` that runs at 6:02 AM every Sunday
2. The job runs a pod from image `@IMG_HELLO@`
3. The job runs the command `echo Hello from the OpenShift cluster`
EOF
}

mod_setup() {
  new_project "$CR_NS"
}

mod_grade() {
  local s mi h dom mon dow img cmd j logs
  local hint="oc create cronjob say-hello --image $IMG_HELLO --schedule '2 6 * * 0' -- echo Hello from the OpenShift cluster"
  section "CronJob definition"
  check "CronJob say-hello exists" "$hint" oc get cronjob say-hello -n $CR_NS
  s=$(jp $CR_NS cronjob/say-hello '{.spec.schedule}')
  read -r mi h dom mon dow <<<"$s"
  check "Schedule is 6:02 every Sunday (found '$s')" "minute hour day-of-month month day-of-week -> 2 6 * * 0" \
    test "${mi#0}" = 2 -a "${h#0}" = 6 -a "$dom" = '*' -a "$mon" = '*' -a \
         \( "$dow" = 0 -o "$dow" = 7 -o "$dow" = SUN -o "$dow" = Sun -o "$dow" = sun \)
  img=$(jp $CR_NS cronjob/say-hello '{.spec.jobTemplate.spec.template.spec.containers[0].image}')
  check "Job image is ${IMG_HELLO%:*} (found '$img')" "" grep -q "${IMG_HELLO%:*}" <<<"$img"
  cmd=$(jp $CR_NS cronjob/say-hello '{.spec.jobTemplate.spec.template.spec.containers[0].command[*]} {.spec.jobTemplate.spec.template.spec.containers[0].args[*]}')
  check "Job command is 'echo Hello from the OpenShift cluster'" "" grep -q "echo Hello from the OpenShift cluster" <<<"$cmd"

  section "Test run"
  if oc get cronjob say-hello -n $CR_NS >/dev/null 2>&1; then
    j="ex280-grade-$(date +%s)"
    oc create job "$j" --from=cronjob/say-hello -n $CR_NS >/dev/null 2>&1
    oc wait --for=condition=complete "job/$j" -n $CR_NS --timeout=120s >/dev/null 2>&1
    logs=$(oc logs "job/$j" -n $CR_NS 2>/dev/null)
    check "A job created from say-hello prints 'Hello from the OpenShift cluster'" "" \
      grep -q "Hello from the OpenShift cluster" <<<"$logs"
    oc delete job "$j" -n $CR_NS --ignore-not-found >/dev/null 2>&1
  else
    fail "A job created from say-hello prints 'Hello from the OpenShift cluster'" "create the cron job first"
  fi
}

mod_reset() {
  delete_project "$CR_NS"
}
