# EX280 Practice Lab

Repeatable practice exercises for Red Hat EX280. They are based on
[bugbiteme/EX280-study](https://github.com/bugbiteme/EX280-study).

> **Note on versions:** the exam this practice targets is based on **OpenShift 4.12**. The scripts were only
> developed and tested on an **OCP 4.20** lab cluster, because that is the cluster available for testing.
> Some commands, defaults and console behaviour differ between 4.12 and 4.20, so treat this as practice for
> the exam topics, not as an exact copy of the exam environment.

A step-by-step guide is in [USAGE.md](USAGE.md).

Each day follows the same cycle:

```
./setup.sh <module|--exam>   ->  do the tasks  ->  ./grade.sh  ->  ./reset.sh  ->  (next day) ./setup.sh ...
```

## Prerequisites

**Cluster**
- OpenShift 4.20.x (the version the scripts were tested on; other versions run with a warning and are untested)
- A **cluster-admin kubeconfig** exported before setup, e.g. `export KUBECONFIG=~/ocp/auth/kubeconfig`
- Healthy ClusterOperators (the `auth` and `selfservice` modules roll out the authentication and apiserver pods)
- **No HTPasswd identity provider configured before you run the lab.** The `auth` module has you create the
  HTPasswd IdP yourself, so start from a cluster whose `oauth/cluster` has no `htpasswd` entry in
  `spec.identityProviders`, and without the lab users (`admin`, `leader`, `developer`, `qa-engineer`) or the
  secret `openshift-config/cluster-users-secret`. Check with:
  `oc get oauth cluster -o jsonpath='{.spec.identityProviders}'`
  Anything that already exists is kept on reset, but grading may be skewed (setup prints a warning).

**Machine that runs the scripts (Linux, bash)**
- `oc` 4.20, `openssl`, `curl`, `htpasswd`, `tar`, `awk`, `sed`, `base64`, `timeout`
- `helm` 3 or 4 (module `packaged` only; `oc kustomize` is built into `oc`)
- Optional: `getent` (route checks are skipped without it), `column` (for `--history`)
- Install htpasswd: `sudo dnf install -y httpd-tools`
- Copy this folder to the bastion (`scp -r` / `git pull`), then run `chmod +x *.sh`

**Network**
- The cluster can pull the images in `config.env` (quay.io, docker.io, registry.access.redhat.com).
  For a disconnected cluster, point `IMG_*` at a mirror in `config.local.env`.
- The machine running `grade.sh` can resolve `*.apps.<cluster-domain>` (otherwise route checks are SKIPPED).

**Storage (`storage` module only)**
- A default StorageClass (or set `STORAGE_CLASS`), or
- An NFS server: set `NFS_SERVER` and `NFS_PATH` (the export must be writable by any UID).

## Daily use
```bash
export KUBECONFIG=/path/to/admin/kubeconfig

./setup.sh                    # list modules
./setup.sh netpol cron        # practise selected modules
./setup.sh --exam             # mock exam: all modules, 3-hour timer
cat ~/ex280/TASKS.md          # task sheet (one file per module in ~/ex280/tasks/)

./grade.sh                    # grade active modules - rerun as often as you like
./grade.sh cron               # grade one module
./grade.sh --history          # score history across days

./reset.sh                    # restore the cluster (asks for confirmation; -y to skip)
```

Setup saves a private copy of your admin kubeconfig to `~/.ex280-lab/`. That means `oc login -u leader` during
practice never affects grading or reset. When everything is reset, `reset.sh` also puts your own kubeconfig back
the way it was: it restores the original current-context and removes the contexts, users and clusters that
`oc login` added. A backup is written to `<kubeconfig>.ex280.bak`.

## Modules
| Module | Topic | Prepared by setup |
|---|---|---|
| `auth` | HTPasswd IdP, users, groups, RBAC, self-provisioner | baseline of OAuth, users, groups, self-provisioners |
| `deploy` | secret to env vars, deployment, service, edge route | project `deploy-app` |
| `storage` | PV/PVC (static NFS or StorageClass), mount, persistence | project `storage-test` + app |
| `reliability` | readiness/liveness probes | project `health-and-readyness` + probe app + route |
| `netsec` | ServiceAccount + anyuid SCC, edge and passthrough routes | project `appsec-scc`, failing nginx apps, certs in `~/ex280/certs` |
| `netpol` | deny-all + namespace/pod-selector NetworkPolicy | projects `network-policy`, `different-project` + apps |
| `selfservice` | quota, LimitRange, project request template | project `template-builder`, baseline of project config |
| `quotas` | scale, resources, HPA, ResourceQuota | project `limits-scale` + app |
| `cron` | CronJob | project `cron-test` |
| `mustgather` | `oc adm must-gather` + archive | **reference only**: shows the commands, nothing is run or graded (output is 10+ GB) |
| `kustomize` | Kustomize base + overlays (`oc apply -k`), namePrefix, labels, annotations, replicas, patches, PDB | projects `kustomize-dev`, `kustomize-prod`, a `base/` and a `dev` overlay in `~/ex280/kustomize` |
| `packaged` | OpenShift Template (`oc new-app --template`) and Helm (repo add, install, upgrade with values files) | projects `tpl-lab`, `helm-repo` (a small chart repository inside the cluster), `helm-dev`, `helm-prod` |
| `operators` | Operator Lifecycle Manager: PackageManifest, OperatorGroup, Subscription, manual InstallPlan approval | project `descheduler-lab` (installs the Kube Descheduler Operator, which is removed again on reset) |
| `scheduling` | Taints and tolerations, nodeSelector / node labels, troubleshooting Pending pods and a wrong service selector | project `sched-lab` with four broken apps; taints and labels on two worker nodes (needs at least 2 plain worker nodes) |

Each module is a single file in `modules/` with four functions: `mod_task`, `mod_setup`, `mod_grade` and
`mod_reset`. To add a new exercise, copy any module and rename it `NN-name.sh`.

## What reset restores
- Deletes every project the module created or that the task asked you to create.
- `auth`:
  - Restores `oauth/cluster` to the exact spec saved at setup.
  - Removes the lab users, identities and groups. Users or groups that existed before setup are kept.
  - Restores `self-provisioners` (subjects + autoupdate annotation).
  - Deletes `cluster-users-secret` if setup didn't find it already there.
- `selfservice`: restores `projects.config/cluster` spec and removes or restores the template `openshift-config/project-request`.
- `storage`: deletes the `hello.txt` test file and PV `pv0001`. Because the PV uses Retain, data on the NFS export would otherwise stay.
- `netsec`: removes the generated certs.
- `packaged`: removes the Helm repository `classroom` from your Helm config if it was not there before setup.
- `operators`: deletes the Subscription, ClusterServiceVersion and OperatorGroup, and the CRDs that the operator installed.
- `scheduling`: removes the taints `datacenter=delhi` and `dedicated=batch` and the labels `ex280-sched` and `dedicated`
  from the worker nodes, and removes `disktype` from nodes that did not have it before setup.

Changing OAuth or the project template makes the `openshift-authentication` and `openshift-apiserver` pods roll
out again, which takes about 2-5 minutes.

## Configuration
Put your overrides in `config.local.env` (git-ignored), for example:
```bash
NFS_SERVER=192.168.10.5        # storage module: practise a static NFS PV like the original repo
NFS_PATH=/exports/ex280        # export must be writable by an arbitrary UID
IMG_HELLO=mirror.lab.local/redhattraining/hello-world-nginx:latest
```

## Differences from the original repo
- "Remove kubeadmin" is skipped, so the lab can be reset every day.
- `reliability` uses a small Python app with the same endpoints. The original build needs a classroom npm mirror.
- `deploy` is new: it is listed as a topic in the original README but has no exercise there.
- Object names that the repo leaves unspecified are fixed so they can be graded: `allow-from-sample-app`,
  `project-quota`, `nginx-tls-certs`, `template-test`.
- `netsec` passthrough uses a prepared `nginx-tls` deployment that waits for its TLS secret.
- Routes are checked with `curl` from the machine you run `grade.sh` on. If the `*.apps` hostnames don't resolve
  there, those checks are **skipped**, not failed.
