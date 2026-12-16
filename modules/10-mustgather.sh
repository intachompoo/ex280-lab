# shellcheck shell=bash
# Manage OpenShift Container Platform - collect data for support
# Source: Manage-OpenShift-Container-Platform.md
#
# Reference only: must-gather of a real cluster is large (10+ GB) and slow, so this
# module just shows the procedure. Nothing is created on the cluster and nothing is graded.
MOD_TITLE="Manage OCP: must-gather for Red Hat support (reference only)"

mod_task() {
  render <<'EOF'
# Manage OpenShift Container Platform (reference only - not graded)

Task as it appears in the exam:

1. Collect the cluster data Red Hat Support needs with must-gather and store it in
   `@WORKDIR@/must-gather`
2. Create a compressed archive `@WORKDIR@/must-gather.tar.gz` of that directory

You do NOT need to run this in the lab (the output is 10+ GB and takes 5-15 minutes).
Learn the commands:

```bash
# 1. collect (runs a pod in a temporary openshift-must-gather-xxxxx namespace,
#    then copies the data back into --dest-dir)
oc adm must-gather --dest-dir=@WORKDIR@/must-gather

# 2. archive it
tar czf @WORKDIR@/must-gather.tar.gz -C @WORKDIR@ must-gather

# check the archive
tar tzf @WORKDIR@/must-gather.tar.gz | head
```

Useful variations:

```bash
oc adm must-gather -h                                   # all options
oc adm must-gather --dest-dir=DIR -- /usr/bin/gather_audit_logs   # audit logs only
oc adm must-gather --image=<operator-must-gather-image>  # operator-specific data
oc adm inspect ns/<namespace> --dest-dir=DIR             # data for one namespace only (small)
```

Notes:
- `--dest-dir` is created if it does not exist; without it the output goes to
  `./must-gather.local.<random>` in the current directory.
- Make sure the filesystem has enough space (output + archive), e.g. `df -h @WORKDIR@`.
- Upload the `.tar.gz` to the Red Hat support case.
EOF
}

mod_setup() { :; }
mod_grade() { info "Reference only - nothing to grade. See $WORKDIR/tasks/mustgather.md"; }
mod_reset() { :; }
