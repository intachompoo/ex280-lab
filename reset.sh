#!/usr/bin/env bash
# Return the cluster to the state it was in before ./setup.sh
# shellcheck source=lib/common.sh
source "$(dirname "$0")/lib/common.sh"

usage() {
  cat <<EOF
Usage: ./reset.sh [-y] [<module>... | all]

  (no module)  reset every active module (normal daily use)
  all          run the reset of every module, active or not (cleanup after a crash)
  -y           do not ask for confirmation
EOF
}

YES=0; ARGS=()
for a in "$@"; do
  case "$a" in
    -y|--yes) YES=1 ;;
    -h|--help) usage; exit 0 ;;
    *) ARGS+=("$a") ;;
  esac
done

use_admin_kc
if [ ${#ARGS[@]} -gt 0 ]; then MODS=$(resolve_modules "${ARGS[@]}") || exit 1; else MODS=$(active_list); fi

if [ -n "${MODS// /}" ]; then
  if [ "$YES" = 0 ]; then
    printf 'Reset modules: %s\nThis deletes the practice projects and restores cluster settings. Continue? [y/N] ' "$MODS"
    read -r ans; case "$ans" in y|Y|yes) ;; *) echo "Aborted"; exit 1 ;; esac
  fi
  for m in $MODS; do
    load_module "$m"
    title "Reset: $m - $MOD_TITLE"
    mod_reset
    active_remove "$m"
    rm -rf "$MSTATE" "$WORKDIR/tasks/$m.md"
  done
  # shellcheck disable=SC2086
  [ -n "$PENDING_NS" ] && { info "Waiting for projects to be deleted..."; wait_ns_gone $PENDING_NS; }
else
  info "No active modules"
fi

if [ -z "$(active_list)" ]; then
  rm -f "$EXAM_FILE" "$WORKDIR/TASKS.md"
  restore_user_context
fi
ok "Reset complete. Run ./setup.sh <module> (or --exam) to start again."
