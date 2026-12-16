# shellcheck shell=bash
# Manage storage for application configuration and data
# Source: Manage-storage-for-application-configuration-and-data.md
MOD_TITLE="Manage storage for application configuration and data"
STO_NS=storage-test

storage_mode() { if [ -n "$NFS_SERVER" ] && [ -n "$NFS_PATH" ]; then echo nfs; else echo sc; fi; }
storage_sc() {
  if [ -n "$STORAGE_CLASS" ]; then echo "$STORAGE_CLASS"; return; fi
  oc get sc -o jsonpath='{range .items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")]}{.metadata.name}{" "}{end}' 2>/dev/null | awk '{print $1}'
}

mod_task() {
  local mode sc; mode=$(bl_get mode); [ -z "$mode" ] && mode=$(storage_mode); sc=$(bl_get sc)
  render <<'EOF'
# Manage storage for application configuration and data

Project `storage-test` with deployment `storage-test-app` already exists.

EOF
  if [ "$mode" = nfs ]; then
    render <<'EOF'
1. Create a PersistentVolume `pv0001`:
   - capacity 1Gi, access mode ReadWriteOnce, reclaim policy Retain
   - NFS server `@NFS_SERVER@`, path `@NFS_PATH@`
2. Create a PVC `storage-test-pvc` (1Gi, RWO, Filesystem) in `storage-test` that binds to `pv0001`
EOF
  else
    echo "1. Check the StorageClasses available in the cluster"
    echo "2. Create a PVC \`storage-test-pvc\` (1Gi, RWO, Filesystem) in \`storage-test\` using StorageClass \`$sc\`"
  fi
  render <<'EOF'
3. Mount the claim into deployment `storage-test-app` at `/mnt/storage-test`
4. From the pod write the text `hello` into `/mnt/storage-test/hello.txt`
5. Delete the pod and confirm the file still exists in the new pod
EOF
}

mod_setup() {
  local mode sc
  mode=$(storage_mode)
  if [ "$mode" = nfs ]; then
    if oc get pv pv0001 >/dev/null 2>&1; then
      warn "PV pv0001 already exists. Run ./reset.sh storage (or delete it) first."; return 1
    fi
    info "Storage mode: static NFS PV ($NFS_SERVER:$NFS_PATH)"
  else
    sc=$(storage_sc)
    if [ -z "$sc" ]; then
      warn "No NFS_SERVER/NFS_PATH configured and no default StorageClass found."
      warn "Set NFS_SERVER + NFS_PATH or STORAGE_CLASS in $LAB_DIR/config.local.env"
      return 1
    fi
    info "Storage mode: dynamic provisioning with StorageClass '$sc'"
  fi
  bl_save mode "$mode"; bl_save sc "$sc"
  new_project "$STO_NS" || return 1
  oc new-app --name storage-test-app --image "$IMG_HELLO" -n "$STO_NS" >/dev/null || return 1
  wait_deploy "$STO_NS" storage-test-app
}

mod_grade() {
  local mode sc vol mp content mt pvc='pvc/storage-test-pvc' since
  mode=$(bl_get mode); [ -z "$mode" ] && mode=$(storage_mode); sc=$(bl_get sc)

  if [ "$mode" = nfs ]; then
    section "PersistentVolume"
    check "PV pv0001 exists" "see the nfs PV example in the OpenShift storage docs" oc get pv pv0001
    check_qty "pv0001 capacity is 1Gi" "" "$(jp - pv/pv0001 '{.spec.capacity.storage}')" 1Gi bytes
    check_eq "pv0001 access mode ReadWriteOnce" "" "$(jp - pv/pv0001 '{.spec.accessModes[*]}')" ReadWriteOnce
    check_eq "pv0001 NFS server" "" "$(jp - pv/pv0001 '{.spec.nfs.server}')" "$NFS_SERVER"
    check_eq "pv0001 NFS path" "" "$(jp - pv/pv0001 '{.spec.nfs.path}')" "$NFS_PATH"
    check_eq "pv0001 reclaim policy Retain" "" "$(jp - pv/pv0001 '{.spec.persistentVolumeReclaimPolicy}')" Retain
  fi

  section "PersistentVolumeClaim"
  check_eq "PVC storage-test-pvc is Bound" "" "$(jp $STO_NS $pvc '{.status.phase}')" Bound
  if [ "$mode" = nfs ]; then
    check_eq "PVC is bound to pv0001" "set spec.volumeName: pv0001 and storageClassName: \"\"" \
      "$(jp $STO_NS $pvc '{.spec.volumeName}')" pv0001
  else
    check_eq "PVC uses StorageClass $sc" "" "$(jp $STO_NS $pvc '{.spec.storageClassName}')" "$sc"
  fi
  check_qty "PVC requests 1Gi" "" "$(jp $STO_NS $pvc '{.spec.resources.requests.storage}')" 1Gi bytes
  check_eq "PVC access mode ReadWriteOnce" "" "$(jp $STO_NS $pvc '{.spec.accessModes[*]}')" ReadWriteOnce

  section "Deployment"
  vol=$(jp $STO_NS deploy/storage-test-app '{.spec.template.spec.volumes[?(@.persistentVolumeClaim.claimName=="storage-test-pvc")].name}')
  check "storage-test-app uses claim storage-test-pvc" \
    "oc set volume deployment/storage-test-app --add --type pvc --claim-name storage-test-pvc --mount-path /mnt/storage-test" \
    test -n "$vol"
  mp=""; [ -n "$vol" ] && mp=$(jp $STO_NS deploy/storage-test-app "{.spec.template.spec.containers[0].volumeMounts[?(@.name==\"$vol\")].mountPath}")
  check_eq "Claim mounted at /mnt/storage-test" "" "$mp" /mnt/storage-test
  check_ge "storage-test-app has a ready pod" "" "$(jp $STO_NS deploy/storage-test-app '{.status.readyReplicas}')" 1

  section "Data"
  content=$(oc exec -n $STO_NS deploy/storage-test-app -- cat /mnt/storage-test/hello.txt 2>/dev/null)
  check_eq "/mnt/storage-test/hello.txt contains 'hello'" "oc rsh deploy/storage-test-app; echo hello > /mnt/storage-test/hello.txt" "$content" hello
  if [ -n "$content" ] && bl_has setup_epoch; then
    since=$(( $(bl_get setup_epoch) - 300 ))
    mt=$(oc exec -n $STO_NS deploy/storage-test-app -- stat -c %Y /mnt/storage-test/hello.txt 2>/dev/null)
    check_ge "hello.txt was written during this session" "stale file from an earlier run? write it again" "$mt" "$since"
  fi
  if [ "$content" = hello ]; then
    info "Deleting the pod to verify persistence..."
    oc delete pod -n $STO_NS -l deployment=storage-test-app --wait=true >/dev/null 2>&1
    wait_deploy $STO_NS storage-test-app 180s
    check_eq "hello.txt survives pod deletion" "" \
      "$(oc exec -n $STO_NS deploy/storage-test-app -- cat /mnt/storage-test/hello.txt 2>/dev/null)" hello
  else
    fail "hello.txt survives pod deletion" "write the file first"
  fi
}

mod_reset() {
  # Retain PV keeps data on the NFS export - remove the test file so the next run starts clean
  oc exec -n $STO_NS deploy/storage-test-app -- rm -f /mnt/storage-test/hello.txt >/dev/null 2>&1
  delete_project $STO_NS
  if bl_has setup_epoch && oc get pv pv0001 >/dev/null 2>&1; then
    oc delete pv pv0001 --wait=false >/dev/null && info "Deleting PV pv0001"
  fi
}
