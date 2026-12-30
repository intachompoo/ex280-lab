# shellcheck shell=bash
# Manage authentication and authorization
# Source: Manage-authentication-and-authorization.md (kubeadmin removal intentionally skipped)
MOD_TITLE="Manage authentication and authorization"

AUTH_USERS="admin leader developer qa-engineer"
AUTH_GROUPS="leaders developers qa"
AUTH_PROJECTS="front-end back-end app-db"

mod_task() {
  render <<'EOF'
# Manage authentication and authorization

Password for every user: `@PASSWORD@`
Work directory for your htpasswd file: `@WORKDIR@/auth`

## Configure an HTPasswd identity provider
- Create user accounts: `admin`, `leader`, `developer`, `qa-engineer`
- Store the htpasswd data in a secret `cluster-users-secret` (key `htpasswd`) in namespace `openshift-config`
- Add an identity provider named `cluster-users` (type HTPasswd) that reads `cluster-users-secret`
  - keep any identity provider that already exists on the cluster

## Account permissions
- `admin` must be able to modify the cluster
- `leader` must be able to create projects
- `developer` and `qa-engineer` must NOT be able to modify the cluster
- No other user may create projects (the change must survive an API server restart)

## Project creation
- Create projects: `front-end`, `back-end`, `app-db`
- `leader` must be admin of all three projects
- `qa-engineer` must have `view` access to `app-db`

## Group management
- Create groups `leaders`, `developers`, `qa`
- `leader` -> `leaders`, `developer` -> `developers`, `qa-engineer` -> `qa`
- Group `leaders` must have `edit` access to `back-end` and `app-db`
- Group `qa` must be able to `view` the `front-end` project but not edit it

(The "remove kubeadmin" task of the original exercise is skipped in this lab.)
EOF
}

mod_setup() {
  local u p
  mkdir -p "$WORKDIR/auth"
  command -v htpasswd >/dev/null 2>&1 || warn "'htpasswd' not found - install it: sudo dnf install -y httpd-tools"

  # Baseline of everything this module may change
  bl_save oauth_spec   "$(jp - oauths.config.openshift.io/cluster '{.spec}')"
  bl_save idp_names    "$(jp - oauths.config.openshift.io/cluster '{.spec.identityProviders[*].name}')"
  bl_save users        "$(oc get users -o jsonpath='{.items[*].metadata.name}' 2>/dev/null)"
  bl_save groups       "$(oc get groups -o jsonpath='{.items[*].metadata.name}' 2>/dev/null)"
  bl_save selfprov_subjects   "$(jp - clusterrolebinding/self-provisioners '{range .subjects[*]}{.kind}:{.name} {end}')"
  bl_save selfprov_autoupdate "$(jp - clusterrolebinding/self-provisioners '{.metadata.annotations.rbac\.authorization\.kubernetes\.io/autoupdate}')"
  if oc get secret cluster-users-secret -n openshift-config >/dev/null 2>&1; then
    bl_save had_secret yes; warn "Secret openshift-config/cluster-users-secret already exists (it will be kept on reset)"
  else
    bl_save had_secret no
  fi

  for u in $AUTH_USERS; do
    in_list "$u" "$(bl_get users)" && warn "User '$u' already exists on the cluster - it will not be deleted on reset, grading may be skewed"
  done
  in_list cluster-users "$(bl_get idp_names)" && warn "Identity provider 'cluster-users' already exists - grading may be skewed"
  for p in $AUTH_PROJECTS; do
    oc get ns "$p" >/dev/null 2>&1 && warn "Project '$p' already exists (it WILL be deleted on reset)"
  done
  case "$(bl_get selfprov_subjects)" in
    *Group:system:authenticated:oauth*) ;;
    *) warn "self-provisioners is already restricted on this cluster - that task will pass without work" ;;
  esac
  return 0
}

# ---- grading helpers
login_ok() {  # login_ok <api> <user>
  local d rc; d=$(mktemp -d)
  oc login "$1" -u "$2" -p "$LAB_PASSWORD" --insecure-skip-tls-verify=true --kubeconfig="$d/kc" >/dev/null 2>&1; rc=$?
  rm -rf "$d"; return $rc
}
asu() {  # impersonation flags for an oauth user + extra groups
  local u="$1" a; shift
  a="--as=$u --as-group=system:authenticated --as-group=system:authenticated:oauth"
  for g in "$@"; do a="$a --as-group=$g"; done
  echo "$a"
}
has_binding() {  # has_binding <ns> <role> <User|Group> <name>
  oc get rolebindings -n "$1" \
    -o jsonpath="{range .items[?(@.roleRef.name==\"$2\")]}{range .subjects[*]}{.kind}:{.name}{\"\n\"}{end}{end}" 2>/dev/null \
    | grep -qx "$3:$4"
}

mod_grade() {
  local u g p n api pair cur
  section "HTPasswd identity provider"
  check "Secret cluster-users-secret in openshift-config has key 'htpasswd'" \
    "oc create secret generic cluster-users-secret --from-file=htpasswd=<file> -n openshift-config" \
    test -n "$(jp openshift-config secret/cluster-users-secret '{.data.htpasswd}')"
  check_eq "Identity provider 'cluster-users' is type HTPasswd" "oc edit oauth cluster" \
    "$(jp - oauths.config.openshift.io/cluster '{.spec.identityProviders[?(@.name=="cluster-users")].type}')" HTPasswd
  check_eq "Identity provider 'cluster-users' reads secret cluster-users-secret" "" \
    "$(jp - oauths.config.openshift.io/cluster '{.spec.identityProviders[?(@.name=="cluster-users")].htpasswd.fileData.name}')" cluster-users-secret
  cur=$(jp - oauths.config.openshift.io/cluster '{.spec.identityProviders[*].name}')
  for n in $(bl_get idp_names); do
    [ "$n" = cluster-users ] && continue
    check "Pre-existing identity provider '$n' was kept" "add the new IdP to the list, do not replace it" in_list "$n" "$cur"
  done
  api=$(api_url)
  for u in $AUTH_USERS; do
    check "User '$u' can log in with password '$LAB_PASSWORD'" \
      "oauth pods may still be rolling out: oc get pods -n openshift-authentication" login_ok "$api" "$u"
  done

  section "Account permissions"
  check_eq "admin can modify the cluster (cluster-admin)" "oc adm policy add-cluster-role-to-user cluster-admin admin" \
    "$(can_i '*' '*' --as=admin)" yes
  # shellcheck disable=SC2046
  check_eq "leader can create projects" "oc adm policy add-cluster-role-to-user self-provisioner leader" \
    "$(can_i create projectrequests $(asu leader leaders))" yes
  for pair in developer:developers qa-engineer:qa; do
    u=${pair%%:*}; g=${pair#*:}
    # shellcheck disable=SC2046
    check_eq "$u can NOT modify the cluster" "" "$(can_i '*' '*' $(asu "$u" "$g"))" no
    # shellcheck disable=SC2046
    check_eq "$u can NOT create projects" "" "$(can_i create projectrequests $(asu "$u" "$g"))" no
  done
  # shellcheck disable=SC2046
  check_eq "Any other authenticated user can NOT create projects" \
    "oc adm policy remove-cluster-role-from-group self-provisioner system:authenticated:oauth" \
    "$(can_i create projectrequests $(asu ex280-random-user))" no
  # "oc adm policy remove-cluster-role-from-group" deletes the binding when its last subject is
  # removed. A deleted binding counts as done; if it still exists it must carry autoupdate=false.
  if oc get clusterrolebinding self-provisioners >/dev/null 2>&1; then
    sp_auto="$(jp - clusterrolebinding/self-provisioners '{.metadata.annotations.rbac\.authorization\.kubernetes\.io/autoupdate}')"
  else
    sp_auto=false
  fi
  check_eq "self-provisioners change is persistent (binding removed or autoupdate=false)" \
    "oc annotate clusterrolebinding self-provisioners rbac.authorization.kubernetes.io/autoupdate=false --overwrite" \
    "$sp_auto" false

  section "Projects"
  for p in $AUTH_PROJECTS; do
    check "Project $p exists" "oc new-project $p" oc get project "$p"
    check "leader is admin of $p" "oc adm policy add-role-to-user admin leader -n $p" has_binding "$p" admin User leader
  done
  check "qa-engineer has view on app-db" "oc adm policy add-role-to-user view qa-engineer -n app-db" \
    has_binding app-db view User qa-engineer

  section "Groups"
  for pair in leaders:leader developers:developer qa:qa-engineer; do
    g=${pair%%:*}; u=${pair#*:}
    check "Group $g exists and contains $u" "oc adm groups new $g; oc adm groups add-users $g $u" \
      in_list "$u" "$(jp - "group/$g" '{.users[*]}')"
  done
  for p in back-end app-db; do
    check "Group leaders has edit on $p" "oc adm policy add-role-to-group edit leaders -n $p" has_binding "$p" edit Group leaders
  done
  check "Group qa has view on front-end" "oc adm policy add-role-to-group view qa -n front-end" has_binding front-end view Group qa
  # shellcheck disable=SC2046
  check_eq "Group qa can NOT edit front-end" "" "$(can_i create deployments -n front-end $(asu qa-engineer qa))" no
}

mod_reset() {
  local p g u i spec bu bg
  for p in $AUTH_PROJECTS; do delete_project "$p"; done
  if ! bl_has users; then
    warn "No baseline recorded for 'auth' - only projects were removed. Cluster settings were not touched."
    return 0
  fi
  bu=$(bl_get users); bg=$(bl_get groups)

  for g in $AUTH_GROUPS; do
    in_list "$g" "$bg" || oc delete group "$g" --ignore-not-found >/dev/null
  done
  for u in $AUTH_USERS; do
    if in_list "$u" "$bu"; then warn "Keeping pre-existing user '$u'"; continue; fi
    oc adm policy remove-cluster-role-from-user cluster-admin "$u" >/dev/null 2>&1
    oc adm policy remove-cluster-role-from-user self-provisioner "$u" >/dev/null 2>&1
    oc adm policy remove-role-from-user view "$u" -n openshift-config >/dev/null 2>&1
    oc delete user "$u" --ignore-not-found >/dev/null
    for i in $(oc get identities -o jsonpath="{range .items[?(@.user.name==\"$u\")]}{.metadata.name}{\" \"}{end}" 2>/dev/null); do
      oc delete identity "$i" --ignore-not-found >/dev/null
    done
  done
  if ! in_list cluster-users "$(bl_get idp_names)"; then
    for i in $(oc get identities -o jsonpath='{range .items[?(@.providerName=="cluster-users")]}{.metadata.name}{" "}{end}' 2>/dev/null); do
      oc delete identity "$i" --ignore-not-found >/dev/null
    done
  fi
  info "Removed lab users, identities and groups"

  # self-provisioners back to baseline
  if in_list "Group:system:authenticated:oauth" "$(bl_get selfprov_subjects)"; then
    oc adm policy add-cluster-role-to-group self-provisioner system:authenticated:oauth \
      --rolebinding-name=self-provisioners >/dev/null 2>&1
    [ -n "$(bl_get selfprov_autoupdate)" ] && oc annotate clusterrolebinding self-provisioners \
      "rbac.authorization.kubernetes.io/autoupdate=$(bl_get selfprov_autoupdate)" --overwrite >/dev/null
    info "Restored self-provisioners for system:authenticated:oauth"
  fi

  # OAuth back to baseline
  spec=$(bl_get oauth_spec); [ -z "$spec" ] && spec='{}'
  if [ "$(jp - oauths.config.openshift.io/cluster '{.spec}')" != "$spec" ]; then
    oc patch oauths.config.openshift.io cluster --type=json \
      -p "[{\"op\":\"add\",\"path\":\"/spec\",\"value\":$spec}]" >/dev/null \
      && info "Restored oauth/cluster spec (oauth pods in openshift-authentication will roll out)"
  fi
  [ "$(bl_get had_secret)" = no ] && oc delete secret cluster-users-secret -n openshift-config --ignore-not-found >/dev/null
  rm -rf "$WORKDIR/auth"
}
