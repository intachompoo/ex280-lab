#!/usr/bin/env bash
# Prepare the cluster for EX280 practice exercises.
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

usage() {
  cat <<EOF
Usage: ./setup.sh [--exam] [--force] <module>... | all

  <module>   one or more modules to prepare (see list below), or 'all'
  --exam     mock exam: start a 3-hour timer (all modules if none are given)
  --force    re-run setup of a module that is already active

Requires: export KUBECONFIG=<cluster-admin kubeconfig>

Modules:
EOF
  list_modules
}

EXAM=0; FORCE=0; ARGS=()
for a in "$@"; do
  case "$a" in
    --exam) EXAM=1 ;;
    --force) FORCE=1 ;;
    -h|--help) usage; exit 0 ;;
    *) ARGS+=("$a") ;;
  esac
done
[ "$EXAM" = 1 ] && [ ${#ARGS[@]} -eq 0 ] && ARGS=(all)
[ ${#ARGS[@]} -eq 0 ] && { usage; exit 1; }
MODS=$(resolve_modules "${ARGS[@]}") || exit 1

prepare_admin_kc
VER=$(oc get clusterversion version -o jsonpath='{.status.desired.version}' 2>/dev/null)
info "Cluster: $(api_url)  version: ${VER:-unknown}  apps domain: $(apps_domain)"
case "$VER" in 4.20.*) ;; *) warn "This lab was written for OCP 4.20.x" ;; esac
for t in openssl curl; do command -v "$t" >/dev/null 2>&1 || warn "'$t' not found - some modules need it"; done

mkdir -p "$WORKDIR/tasks"
DONE=""
for m in $MODS; do
  load_module "$m"
  if is_active "$m" && [ "$FORCE" = 0 ]; then
    warn "Module '$m' is already active - run ./reset.sh $m first (or use --force)"; continue
  fi
  title "Setup: $m - $MOD_TITLE"
  mkdir -p "$MSTATE"
  [ -f "$MSTATE/setup_epoch" ] || bl_save setup_epoch "$(date +%s)"
  if mod_setup; then
    active_add "$m"
    mod_task > "$WORKDIR/tasks/$m.md"
    DONE="$DONE $m"
    ok "Module '$m' ready -> $WORKDIR/tasks/$m.md"
  else
    rm -rf "$MSTATE"
    err "Setup of module '$m' failed or was skipped (see messages above)"
  fi
done

# Combined task sheet for all active modules
{
  echo "# EX280 practice - $(date '+%Y-%m-%d %H:%M')"
  echo
  echo "Cluster: $(api_url)   Apps domain: $(apps_domain)"
  echo "Grade any time with ./grade.sh   Reset with ./reset.sh"
  [ "$EXAM" = 1 ] && echo && echo "MOCK EXAM: 3 hours. Pass mark ${PASS_MARK}%."
  for m in $(all_modules); do
    is_active "$m" && [ -f "$WORKDIR/tasks/$m.md" ] && { echo; echo "---"; echo; cat "$WORKDIR/tasks/$m.md"; }
  done
} > "$WORKDIR/TASKS.md"

if [ "$EXAM" = 1 ] && [ -n "$DONE" ]; then
  date +%s > "$EXAM_FILE"
  title "Mock exam started $(date '+%H:%M') - ends $(date -d "@$(( $(date +%s) + EXAM_SECONDS ))" '+%H:%M' 2>/dev/null)"
  echo "Tasks: $WORKDIR/TASKS.md"
elif [ -n "$DONE" ]; then
  # shellcheck disable=SC2086
  set -- $DONE
  if [ $# -eq 1 ]; then echo; cat "$WORKDIR/tasks/$1.md"; fi
  echo; info "All active tasks: $WORKDIR/TASKS.md"
fi
