# shellcheck shell=bash
# Common helpers for the EX280 practice lab. Sourced by setup.sh / grade.sh / reset.sh.

LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../config.env
source "$LAB_DIR/config.env"
# shellcheck disable=SC1091
[ -f "$LAB_DIR/config.local.env" ] && source "$LAB_DIR/config.local.env"

MODULES_DIR="$LAB_DIR/modules"
ADMIN_KC="$STATE_DIR/admin.kubeconfig"
ACTIVE_FILE="$STATE_DIR/active"
HISTORY_FILE="$STATE_DIR/history.csv"
EXAM_FILE="$STATE_DIR/exam.start"
EXAM_SECONDS=$((3 * 3600))
PASS_MARK=70
PENDING_NS=""

# ---------------------------------------------------------------- output
if [ -t 1 ]; then
  R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; B=$'\e[34m'; C=$'\e[36m'; BD=$'\e[1m'; N=$'\e[0m'
else
  R=""; G=""; Y=""; B=""; C=""; BD=""; N=""
fi
info()    { echo "${B}[INFO]${N} $*"; }
ok()      { echo "${G}[ OK ]${N} $*"; }
warn()    { echo "${Y}[WARN]${N} $*" >&2; }
err()     { echo "${R}[ERR ]${N} $*" >&2; }
die()     { err "$*"; exit 1; }
title()   { echo; echo "${BD}${C}==== $* ====${N}"; }
section() { echo "  ${BD}-- $* --${N}"; }

# ---------------------------------------------------------------- small utils
in_list() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }

# Kubernetes quantity -> bytes (1Gi, 512Mi, 1G, 1000M ...)
to_bytes() {
  awk -v q="$1" 'BEGIN{
    if (q == "") { print ""; exit }
    n = q; sub(/[A-Za-z]+$/, "", n); u = substr(q, length(n) + 1); m = 1
    if (u=="Ki") m=1024; else if (u=="Mi") m=1024^2; else if (u=="Gi") m=1024^3; else if (u=="Ti") m=1024^4
    else if (u=="k"||u=="K") m=1000; else if (u=="M") m=1e6; else if (u=="G") m=1e9; else if (u=="T") m=1e12
    else if (u=="m") m=0.001
    printf "%.0f\n", n * m }'
}
# CPU quantity -> millicores (100m, 0.5, 3)
to_milli() {
  awk -v q="$1" 'BEGIN{
    if (q == "") { print ""; exit }
    if (q ~ /m$/) { sub(/m$/, "", q); printf "%.0f\n", q } else printf "%.0f\n", q * 1000 }'
}

# ---------------------------------------------------------------- modules
all_modules() {
  local f b
  for f in "$MODULES_DIR"/[0-9][0-9]-*.sh; do
    b=$(basename "$f" .sh); echo "${b#*-}"
  done
}
module_file() {
  local f
  for f in "$MODULES_DIR"/[0-9][0-9]-"$1".sh; do
    [ -f "$f" ] && { echo "$f"; return 0; }
  done
  return 1
}
# resolve_modules <names|all>... -> ordered, de-duplicated list
resolve_modules() {
  local a out=""
  for a in "$@"; do
    if [ "$a" = all ]; then
      out="$out $(all_modules | tr '\n' ' ')"
    elif module_file "$a" >/dev/null; then
      out="$out $a"
    else
      err "Unknown module: $a"
      echo "Available modules: $(all_modules | tr '\n' ' ')" >&2
      return 1
    fi
  done
  # shellcheck disable=SC2086
  printf '%s\n' $out | awk 'NF && !seen[$0]++' | tr '\n' ' '
}
load_module() {
  MOD_ID="$1"; MSTATE="$STATE_DIR/modules/$1"; MOD_TITLE=""
  unset -f mod_task mod_setup mod_grade mod_reset
  # shellcheck disable=SC1090
  source "$(module_file "$1")"
}
list_modules() {
  local m
  for m in $(all_modules); do
    load_module "$m"
    if is_active "$m"; then printf "  %-12s %s ${G}(active)${N}\n" "$m" "$MOD_TITLE"
    else printf "  %-12s %s\n" "$m" "$MOD_TITLE"; fi
  done
}

# ---------------------------------------------------------------- active modules / baseline state
active_list()   { [ -f "$ACTIVE_FILE" ] && tr '\n' ' ' < "$ACTIVE_FILE"; }
is_active()     { [ -f "$ACTIVE_FILE" ] && grep -qx "$1" "$ACTIVE_FILE"; }
active_add()    { is_active "$1" || echo "$1" >> "$ACTIVE_FILE"; }
active_remove() {
  [ -f "$ACTIVE_FILE" ] || return 0
  grep -vx "$1" "$ACTIVE_FILE" > "$ACTIVE_FILE.tmp"; mv "$ACTIVE_FILE.tmp" "$ACTIVE_FILE"
}
bl_save() { mkdir -p "$MSTATE"; printf '%s' "$2" > "$MSTATE/$1"; }
bl_get()  { [ -f "$MSTATE/$1" ] && cat "$MSTATE/$1"; }
bl_has()  { [ -f "$MSTATE/$1" ]; }

# Replace placeholders in task text
render() {
  local apps; apps=$(apps_domain)
  sed -e "s|@WORKDIR@|$WORKDIR|g" -e "s|@APPS@|${apps:-<apps-domain>}|g" \
      -e "s|@PASSWORD@|$LAB_PASSWORD|g" -e "s|@IMG_HELLO@|$IMG_HELLO|g" -e "s|@IMG_REPO@|${IMG_HELLO%:*}|g" \
      -e "s|@NFS_SERVER@|$NFS_SERVER|g" -e "s|@NFS_PATH@|$NFS_PATH|g"
}

# ---------------------------------------------------------------- kubeconfig handling
# All lab scripts run with a private copy of the admin kubeconfig, so `oc login -u leader`
# during practice never affects setup/grade/reset.
is_admin_env() { [ "$(oc auth can-i '*' '*' --all-namespaces 2>/dev/null)" = yes ]; }

capture_admin_kc() {
  local src="${KUBECONFIG:-$HOME/.kube/config}"
  oc config view --flatten --minify > "$ADMIN_KC.tmp" 2>/dev/null || die "Cannot read current kubeconfig"
  chmod 600 "$ADMIN_KC.tmp"; mv "$ADMIN_KC.tmp" "$ADMIN_KC"
  echo "$src" > "$STATE_DIR/kubeconfig.path"
  oc config current-context > "$STATE_DIR/kubeconfig.context" 2>/dev/null
  oc config view -o jsonpath='{.contexts[*].name}' > "$STATE_DIR/kubeconfig.contexts" 2>/dev/null
  oc config view -o jsonpath='{.users[*].name}'    > "$STATE_DIR/kubeconfig.users" 2>/dev/null
  oc config view -o jsonpath='{.clusters[*].name}' > "$STATE_DIR/kubeconfig.clusters" 2>/dev/null
  info "Saved admin credentials from $src (context: $(cat "$STATE_DIR/kubeconfig.context"))"
}

prepare_admin_kc() {
  command -v oc >/dev/null 2>&1 || die "'oc' not found in PATH"
  mkdir -p "$STATE_DIR"; chmod 700 "$STATE_DIR"
  if [ -z "$(active_list)" ] && is_admin_env; then
    capture_admin_kc
  elif [ -f "$ADMIN_KC" ] && KUBECONFIG="$ADMIN_KC" is_admin_env; then
    :
  elif is_admin_env; then
    capture_admin_kc
  else
    die "No cluster-admin credentials found. Run: export KUBECONFIG=<admin kubeconfig>  and retry."
  fi
  export KUBECONFIG="$ADMIN_KC"
}

use_admin_kc() {
  if [ -f "$ADMIN_KC" ] && KUBECONFIG="$ADMIN_KC" is_admin_env; then
    export KUBECONFIG="$ADMIN_KC"
  else
    prepare_admin_kc
  fi
}

# Put the user's own kubeconfig back the way it was at setup time:
# original current-context, and remove contexts/users/clusters added by `oc login` during practice.
restore_user_context() {
  local p ctx x
  p=$(cat "$STATE_DIR/kubeconfig.path" 2>/dev/null); ctx=$(cat "$STATE_DIR/kubeconfig.context" 2>/dev/null)
  [ -n "$p" ] && [ -n "$ctx" ] || return 0
  case "$p" in *:*) warn "KUBECONFIG has several files; not touching it."; return 0 ;; esac
  [ -f "$p" ] || return 0
  KUBECONFIG="$p" oc config get-contexts "$ctx" >/dev/null 2>&1 || { warn "Context '$ctx' no longer exists in $p"; return 0; }

  cp -p "$p" "$p.ex280.bak"
  KUBECONFIG="$p" oc config use-context "$ctx" >/dev/null
  for x in $(KUBECONFIG="$p" oc config view -o jsonpath='{.contexts[*].name}'); do
    in_list "$x" "$(cat "$STATE_DIR/kubeconfig.contexts" 2>/dev/null)" || KUBECONFIG="$p" oc config delete-context "$x" >/dev/null 2>&1
  done
  for x in $(KUBECONFIG="$p" oc config view -o jsonpath='{.users[*].name}'); do
    in_list "$x" "$(cat "$STATE_DIR/kubeconfig.users" 2>/dev/null)" || KUBECONFIG="$p" oc config delete-user "$x" >/dev/null 2>&1
  done
  for x in $(KUBECONFIG="$p" oc config view -o jsonpath='{.clusters[*].name}'); do
    in_list "$x" "$(cat "$STATE_DIR/kubeconfig.clusters" 2>/dev/null)" || KUBECONFIG="$p" oc config delete-cluster "$x" >/dev/null 2>&1
  done
  ok "Restored $p (context '$ctx', backup: $p.ex280.bak)"
}

# ---------------------------------------------------------------- cluster helpers
apps_domain() { oc get ingresses.config.openshift.io cluster -o jsonpath='{.spec.domain}' 2>/dev/null; }
api_url()     { oc whoami --show-server 2>/dev/null; }

# jp <namespace|-> <resource/name> <jsonpath>
jp() {
  if [ "$1" = "-" ]; then oc get "$2" -o jsonpath="$3" 2>/dev/null
  else oc get -n "$1" "$2" -o jsonpath="$3" 2>/dev/null; fi
}
can_i() { oc auth can-i "$@" 2>/dev/null | head -n1 | tr -d '[:space:]'; }

new_project() {
  local ns="$1" phase i
  phase=$(oc get ns "$ns" -o jsonpath='{.status.phase}' 2>/dev/null)
  if [ "$phase" = Terminating ]; then
    info "Waiting for old project $ns to finish terminating..."; wait_ns_gone "$ns"; phase=""
  fi
  if [ -n "$phase" ]; then warn "Project $ns already exists - reusing it"; return 0; fi
  oc adm new-project "$ns" >/dev/null || return 1
  for i in $(seq 1 30); do oc get sa default -n "$ns" >/dev/null 2>&1 && return 0; sleep 2; done
}
delete_project() {
  oc get ns "$1" >/dev/null 2>&1 || return 0
  oc delete project "$1" --wait=false >/dev/null 2>&1 && info "Deleting project $1"
  PENDING_NS="$PENDING_NS $1"
}
wait_ns_gone() {
  local ns i
  for ns in "$@"; do
    for i in $(seq 1 120); do oc get ns "$ns" >/dev/null 2>&1 || break; sleep 2; done
    oc get ns "$ns" >/dev/null 2>&1 && warn "Project $ns is still terminating"
  done
}
wait_deploy() {
  oc rollout status "deployment/$2" -n "$1" --timeout="${3:-300s}" >/dev/null 2>&1 \
    || warn "deployment/$2 in $1 is not ready yet (check: oc get pods -n $1)"
}
# HTTP code of url as seen from inside a deployment's pod
pod_http_code() { oc exec -n "$1" "deploy/$2" -- curl -s -m 4 -o /dev/null -w '%{http_code}' "$3" 2>/dev/null; }

# ---------------------------------------------------------------- grading
grade_reset() { PASS_N=0; TOTAL_N=0; SKIP_N=0; }
pass() { PASS_N=$((PASS_N + 1)); TOTAL_N=$((TOTAL_N + 1)); echo "  ${G}PASS${N}  $1"; }
fail() {
  TOTAL_N=$((TOTAL_N + 1)); echo "  ${R}FAIL${N}  $1"
  [ -n "${2:-}" ] && echo "        ${Y}hint:${N} $2"
  return 0
}
skip() { SKIP_N=$((SKIP_N + 1)); echo "  ${Y}SKIP${N}  $1${2:+  ($2)}"; }

# check <desc> <hint> <command...>   - pass if command succeeds
check() { local d="$1" h="$2"; shift 2; if "$@" >/dev/null 2>&1; then pass "$d"; else fail "$d" "$h"; fi; }
# check_eq <desc> <hint> <actual> <expected>
check_eq() {
  if [ "$3" = "$4" ]; then pass "$1"
  else fail "$1" "${2:+$2  }[expected '$4', found '${3:-<none>}']"; fi
}
# check_ge <desc> <hint> <actual> <min>
check_ge() {
  local a="${3:-0}"; case "$a" in ''|*[!0-9]*) a=0 ;; esac
  if [ "$a" -ge "$4" ]; then pass "$1"; else fail "$1" "${2:+$2  }[expected >= $4, found '${3:-<none>}']"; fi
}
# check_qty <desc> <hint> <actual> <expected> <bytes|cpu>
check_qty() {
  local a e
  if [ "$5" = cpu ]; then a=$(to_milli "$3"); e=$(to_milli "$4"); else a=$(to_bytes "$3"); e=$(to_bytes "$4"); fi
  if [ -n "$a" ] && [ "$a" = "$e" ]; then pass "$1"
  else fail "$1" "${2:+$2  }[expected '$4', found '${3:-<none>}']"; fi
}
# check_url <desc> <hint> <url> <regex>  - SKIP if the hostname does not resolve from this machine
check_url() {
  local host
  host=$(printf '%s' "$3" | sed -E 's#^[a-z]+://([^/:]+).*#\1#')
  if [ -z "$host" ] || [ "$host" = "$3" ]; then fail "$1" "route/host not found"; return; fi
  if ! getent hosts "$host" >/dev/null 2>&1; then skip "$1" "cannot resolve $host from this machine"; return; fi
  if curl -sk -m 10 "$3" 2>/dev/null | grep -qE "$4"; then pass "$1"; else fail "$1" "$2"; fi
}
