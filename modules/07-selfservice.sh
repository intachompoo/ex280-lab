# shellcheck shell=bash
# Enable developer self-service: quota, limit range, project template
# Source: Enable-developer-self-service.md
MOD_TITLE="Enable developer self-service (project template)"
SS_NS=template-builder
SS_TEST=template-test

mod_task() {
  render <<'EOF'
# Enable developer self-service

Project `template-builder` already exists.

1. In `template-builder` create a ResourceQuota named `memory`: workloads cannot request
   a total of more than 1 GiB of RAM and cannot use (limit) more than 2 GiB of RAM
2. In `template-builder` create a LimitRange named `memory` where each container has:
   - default memory request 256 MiB
   - default memory limit 512 MiB
   - minimum memory request 128 MiB
   - maximum memory 1 GiB
3. Create a project template `project-request` in `openshift-config` that adds the same
   quota and limit range to every new project
4. Configure the cluster to use that template for new projects
5. Create project `template-test` and confirm it gets the quota and limit range
   (the openshift-apiserver pods need a minute or two to roll out after step 4)
EOF
}

mod_setup() {
  bl_save project_spec "$(jp - projects.config.openshift.io/cluster '{.spec}')"
  if oc get template project-request -n openshift-config >/dev/null 2>&1; then
    oc get template project-request -n openshift-config -o yaml > "$MSTATE/template-backup.yaml"
    bl_save had_template yes
    warn "Template openshift-config/project-request already exists - it will be restored on reset"
  else
    bl_save had_template no
  fi
  [ -n "$(jp - projects.config.openshift.io/cluster '{.spec.projectRequestTemplate.name}')" ] && \
    warn "A project request template is already configured - it will be restored on reset"
  new_project "$SS_NS"
}

grade_limits() {  # grade_limits <ns> <label>
  local ns="$1" l="$2" lr='{.spec.limits[?(@.type=="Container")]'
  check_qty "$l: quota requests.memory = 1Gi" "oc create quota memory --hard=requests.memory=1Gi,limits.memory=2Gi" \
    "$(jp "$ns" resourcequota/memory '{.spec.hard.requests\.memory}')" 1Gi bytes
  check_qty "$l: quota limits.memory = 2Gi" "" "$(jp "$ns" resourcequota/memory '{.spec.hard.limits\.memory}')" 2Gi bytes
  check_qty "$l: limitrange defaultRequest memory = 256Mi" "" "$(jp "$ns" limitrange/memory "$lr.defaultRequest.memory}")" 256Mi bytes
  check_qty "$l: limitrange default (limit) memory = 512Mi" "" "$(jp "$ns" limitrange/memory "$lr.default.memory}")" 512Mi bytes
  check_qty "$l: limitrange min memory = 128Mi" "" "$(jp "$ns" limitrange/memory "$lr.min.memory}")" 128Mi bytes
  check_qty "$l: limitrange max memory = 1Gi" "" "$(jp "$ns" limitrange/memory "$lr.max.memory}")" 1Gi bytes
}

mod_grade() {
  local kinds
  section "Project template-builder"
  grade_limits "$SS_NS" "$SS_NS"

  section "Project template"
  check "Template project-request exists in openshift-config" \
    "oc adm create-bootstrap-project-template -o yaml > template.yaml; edit; oc create -f template.yaml -n openshift-config" \
    oc get template project-request -n openshift-config
  kinds=$(jp openshift-config template/project-request '{.objects[*].kind}')
  check "Template contains a ResourceQuota" "" in_list ResourceQuota "$kinds"
  check "Template contains a LimitRange" "" in_list LimitRange "$kinds"
  check "Template does not hard-code namespace template-builder" "replace it with \${PROJECT_NAME}" \
    test -z "$(oc get template project-request -n openshift-config -o yaml 2>/dev/null | grep 'namespace: template-builder')"
  check_eq "Cluster uses template project-request" \
    "oc edit projects.config.openshift.io cluster  -> spec.projectRequestTemplate.name: project-request" \
    "$(jp - projects.config.openshift.io/cluster '{.spec.projectRequestTemplate.name}')" project-request

  section "Project template-test"
  check "Project template-test exists" "oc new-project template-test" oc get project "$SS_TEST"
  grade_limits "$SS_TEST" "$SS_TEST"
}

mod_reset() {
  local spec
  delete_project "$SS_NS"
  delete_project "$SS_TEST"
  bl_has project_spec || { warn "No baseline for 'selfservice' - cluster project config not touched"; return 0; }
  spec=$(bl_get project_spec); [ -z "$spec" ] && spec='{}'
  if [ "$(jp - projects.config.openshift.io/cluster '{.spec}')" != "$spec" ]; then
    oc patch projects.config.openshift.io cluster --type=json \
      -p "[{\"op\":\"add\",\"path\":\"/spec\",\"value\":$spec}]" >/dev/null \
      && info "Restored projects.config/cluster spec (openshift-apiserver will roll out)"
  fi
  case "$(bl_get had_template)" in
    no)  oc delete template project-request -n openshift-config --ignore-not-found >/dev/null ;;
    yes) oc delete template project-request -n openshift-config --ignore-not-found >/dev/null
         sed -E '/^  (resourceVersion|uid|creationTimestamp|generation):/d' "$MSTATE/template-backup.yaml" \
           | oc create -f - >/dev/null && info "Restored original template project-request" ;;
  esac
  info "Delete any other projects you created while testing the template."
}
