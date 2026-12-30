# EX280 Practice Lab - Usage Guide

These scripts let you practise the Red Hat EX280 exam on a lab cluster. The exercises are based on
[bugbiteme/EX280-study](https://github.com/bugbiteme/EX280-study).

> **Note on versions:** the exam this practice targets is based on **OpenShift 4.12**. The scripts were only
> developed and tested on an **OCP 4.20** cluster, because that is the cluster available for testing.
> Commands, defaults and console behaviour differ a little between 4.12 and 4.20, so use this to practise the
> exam topics, not as an exact copy of the exam environment.

Every day follows the same cycle:

```
./setup.sh  ->  do the tasks  ->  ./grade.sh  ->  ./reset.sh  ->  (next day) ./setup.sh ...
```

| Script | What it does |
|---|---|
| `setup.sh` | Prepares projects, apps and the task files, and records a baseline of the cluster's current state |
| `grade.sh` | Checks your answers, prints PASS/FAIL with a hint for each failure, and saves the score history |
| `reset.sh` | Removes everything you did and restores the cluster and your kubeconfig to the state before setup |

---

## 1. First-time preparation (once)

The machine that runs the scripts (bastion) needs:

- `oc` 4.20, `openssl`, `curl`, `htpasswd`, `tar`, `awk`, `sed`, `base64`, `timeout` (optional: `getent`, `column`)
- `htpasswd`: install with `sudo dnf install -y httpd-tools`
- A **cluster-admin** kubeconfig
- The cluster must be able to pull the images listed in `config.env`. For a disconnected cluster, point them at a
  mirror registry (see section 6).
- **No HTPasswd identity provider configured before you run the lab.** The `auth` module has you create it
  yourself, so start from a cluster whose `oauth/cluster` has no `htpasswd` entry in `spec.identityProviders`,
  and without the lab users (`admin`, `leader`, `developer`, `qa-engineer`) or the secret
  `openshift-config/cluster-users-secret`. Check with:
  `oc get oauth cluster -o jsonpath='{.spec.identityProviders}'`
  Anything that already exists is kept on reset, but grading may be skewed (setup prints a warning).
- For the `storage` module: a default StorageClass (or set `STORAGE_CLASS`), or an NFS server
  (set `NFS_SERVER` and `NFS_PATH`).
- The machine that runs `grade.sh` must resolve `*.apps.<cluster-domain>`, otherwise the route checks are SKIPPED.

See the Prerequisites section of [README.md](README.md) for the full list.

Copy the folder to the bastion and make the scripts executable:

```bash
scp -r ex280-lab <user>@<bastion-ip>:~/
ssh <user>@<bastion-ip>
cd ~/ex280-lab
chmod +x *.sh
```

---

## 2. Daily use

### 2.1 Always start with the admin kubeconfig

```bash
export KUBECONFIG=~/ocp/auth/kubeconfig
cd ~/ex280-lab
```

### 2.2 Setup: choose how to practise

```bash
./setup.sh                      # list all modules
./setup.sh netpol cron          # practise selected modules
./setup.sh all                  # prepare every module (no timer)
./setup.sh --exam               # mock exam: all modules + 3-hour timer
./setup.sh --exam auth deploy   # timer, but only the chosen modules
```

When setup finishes you get the task files (in English, like the real exam):

```bash
cat ~/ex280/TASKS.md            # tasks of all active modules in one file
cat ~/ex280/tasks/netpol.md     # one file per module
```

### 2.3 Do the tasks

Use `oc` or the web console as you like. You can `oc login -u leader` or switch to other users while working;
this does not affect grading or reset, because setup keeps a private copy of the admin kubeconfig in
`~/.ex280-lab/`.

### 2.4 Grade (as often as you like)

```bash
./grade.sh                  # grade all active modules
./grade.sh cron             # grade one module
./grade.sh --history        # last 30 results
./grade.sh --history 100    # last 100 results
```

Example output:

```
==== Grading: cron - Cron jobs ====
  PASS  CronJob say-hello exists
  FAIL  Schedule is 6:02 every Sunday (found '2 6 * * *')
        hint: minute hour day-of-month month day-of-week -> 2 6 * * 0
  Score: 4/5 (80%)

==== Summary ====
  cron           4/5     80%
  netpol        11/11   100%
  Overall: 90% - PASS (pass mark 70%)
  Exam time used: 1h 42m
```

- **PASS / FAIL**: one line per check. Every FAIL has a `hint:` that points to the fix.
- **SKIP**: the check was not run and does not count, e.g. the grading machine cannot resolve `*.apps` names.
- **Overall**: the average of all graded modules; the pass mark is 70% (shown when more than one module is graded).
- **Exam time used**: shown only if you started with `--exam`; turns red after 3 hours.

### 2.5 Reset: restore the cluster

```bash
./reset.sh          # reset all active modules (asks for confirmation)
./reset.sh -y       # no confirmation
./reset.sh netpol   # reset one module
./reset.sh -y all   # reset every module, active or not (use after a crash or an aborted run)
```

If OAuth or the project template was changed (modules `auth`, `selfservice`), the `openshift-authentication`
and `openshift-apiserver` pods roll out again, which takes about 2-5 minutes. Wait for the ClusterOperators to
settle before the next setup:

```bash
oc get co authentication openshift-apiserver
```

---

## 3. Modules

| Module | Topic | Prepared by setup |
|---|---|---|
| `auth` | HTPasswd IdP, users, groups, RBAC, self-provisioner | baseline of OAuth, users, groups, self-provisioners |
| `deploy` | secret to env vars, deployment, service, edge route | project `deploy-app` |
| `storage` | PV/PVC, mount, data survives pod deletion | project `storage-test` + app |
| `reliability` | readiness / liveness probes | project `health-and-readyness` + app + route |
| `netsec` | ServiceAccount + `anyuid` SCC, edge / passthrough routes | project `appsec-scc`, a failing nginx app, certs in `~/ex280/certs` |
| `netpol` | deny-all + namespace/pod selector NetworkPolicy | projects `network-policy`, `different-project` + apps |
| `selfservice` | quota, LimitRange, project request template | project `template-builder` + baseline of project config |
| `quotas` | scale, resources, HPA, ResourceQuota | project `limits-scale` + app |
| `cron` | CronJob | project `cron-test` |
| `mustgather` | `oc adm must-gather` + tar | **reference only**: shows the commands, nothing is run or graded |
| `kustomize` | Kustomize base + overlays, `oc apply -k` | projects `kustomize-dev`, `kustomize-prod` + a `base/` and a `dev` overlay in `~/ex280/kustomize` |
| `packaged` | OpenShift Template and Helm chart (install, upgrade) | projects `tpl-lab`, `helm-repo` (chart repository inside the cluster), `helm-dev`, `helm-prod` |
| `operators` | OLM: OperatorGroup, Subscription, manual InstallPlan | project `descheduler-lab`; the Kube Descheduler Operator is installed by you and removed on reset |
| `scheduling` | Taints/tolerations, nodeSelector, troubleshooting Pending pods | project `sched-lab` with four broken apps; taints and labels on two worker nodes |

Notes:

- `auth`: all users get the password `redhat` (change it with `LAB_PASSWORD`). There is **no task to delete
  kubeadmin**, because the lab is reset every day and you keep using your original kubeconfig.
- `storage`: without `NFS_SERVER` the default StorageClass is used.
- `reliability`: the liveness check passes when the container has restarted at least once after calling
  `/flip?op=kill`. Wait about 30-40 seconds.
- `mustgather`: the commands are in `~/ex280/tasks/mustgather.md`. A real must-gather is over 10 GB, so it is not run.
- `packaged`: needs the `helm` CLI on the machine that runs the scripts. Setup builds a tiny chart repository inside
  the cluster, so no internet access to a chart repository is needed. Reset removes the Helm repository `classroom`
  from your Helm config again (repositories you had before are kept).
- `operators`: needs a healthy Red Hat Operators catalog (`oc get catalogsource -n openshift-marketplace`). The
  Kube Descheduler Operator must not be installed on the cluster already.
  `oc get csv -n descheduler-lab` also lists operators that are installed for all namespaces; filter with `| grep descheduler`.
- `scheduling`: needs at least 2 plain worker nodes (not master, not infra). Setup adds `NoSchedule` taints to two of
  them, which only affects new pods without a toleration; running pods stay where they are. Reset removes the taints.

---

## 4. What reset restores

- Deletes every project that setup created and every project the tasks asked you to create.
- `auth`
  - Restores `oauth/cluster` to the spec saved at setup.
  - Deletes the lab users, identities and groups. Anything that existed before setup is kept.
  - Restores `self-provisioners` (subjects and the autoupdate annotation).
  - Deletes the secret `cluster-users-secret` if it did not exist at setup.
- `selfservice`: restores the `projects.config/cluster` spec and removes or restores the template
  `openshift-config/project-request`.
- `storage`: deletes the test file `hello.txt` and the PV `pv0001`.
- `netsec`: deletes the generated certificates.
- Your kubeconfig: restores the original current context and removes the contexts, users and clusters that
  `oc login` added (done when no module is active any more; a backup is kept in `<kubeconfig>.ex280.bak`).

---

## 5. Files and folders

| Path | Contents |
|---|---|
| `~/ex280-lab/` | the scripts |
| `~/ex280/TASKS.md`, `~/ex280/tasks/*.md` | the tasks |
| `~/ex280/certs/` | certificates for the `netsec` module (CA is `ex280-CA.pem`) |
| `~/.ex280-lab/active` | modules that are currently active |
| `~/.ex280-lab/history.csv` | score history (delete it to start counting again) |
| `~/.ex280-lab/modules/` | per-module baselines (do not delete while a module is active) |

---

## 6. Configuration (config.local.env)

Defaults live in `config.env`. To change them, create `config.local.env` in the same folder (it is git-ignored):

```bash
LAB_PASSWORD=redhat123                      # password of the htpasswd users
WORKDIR=/var/tmp/ex280                      # where tasks and work files go
NFS_SERVER=192.168.10.5                     # storage: practise a static NFS PV
NFS_PATH=/exports/ex280                     #   the export must be writable by any UID
STORAGE_CLASS=nfs-csi                       # storage: StorageClass to use (empty = cluster default)
IMG_HELLO=mirror.lab.local/redhattraining/hello-world-nginx:latest   # image from a mirror registry
```

---

## 7. Troubleshooting

| Symptom | Fix |
|---|---|
| `No active modules` when grading | Setup was not run, or the lab was already reset. Run `./setup.sh <module>`. |
| Setup says a module is already active | Run `./reset.sh <module>` first, or use `./setup.sh --force <module>`. |
| `No cluster-admin credentials found` | You forgot `export KUBECONFIG=...`, or the current context is not an admin. |
| A run was aborted or the cluster is not clean | Run `./reset.sh -y all`. |
| Pods in `ImagePullBackOff` | The cluster cannot pull the image. Point `IMG_*` at a mirror in `config.local.env`. |
| Route checks show SKIP | The grading machine cannot resolve `*.apps.<cluster>`. Fix DNS or add the names to `/etc/hosts`. |
| A new user cannot log in right after the OAuth change | Wait 2-5 minutes for the `openshift-authentication` pods to roll out. |
| A project stays in `Terminating` | Setup and reset wait for it. If it hangs, inspect it with `oc get ns <name> -o yaml`. |

---

## 8. Example: one practice day

```bash
export KUBECONFIG=~/ocp/auth/kubeconfig
cd ~/ex280-lab

./setup.sh --exam            # start the 3-hour timer
less ~/ex280/TASKS.md        # read the tasks

# ... do the tasks ...

./grade.sh                   # check the score; fix the FAILs and grade again
./grade.sh --history         # compare with previous days
./reset.sh -y                # restore the cluster for tomorrow
```
