# shellcheck shell=bash
# Configure applications for reliability (health probes)
# Source: Configure-applications-for-reliability.md
# The original builds a Node.js app through a classroom npm mirror; here an equivalent small
# Python app with the same endpoints (/ready, /healthz, /flip?op=kill) is used instead.
MOD_TITLE="Configure applications for reliability"
REL_NS=health-and-readyness

mod_task() {
  render <<'EOF'
# Configure applications for reliability

Project `health-and-readyness` runs deployment `probes`, exposed at
http://probes-health-and-readyness.@APPS@

App endpoints: `/` , `/ready` , `/healthz` , `/flip?op=kill` (makes /healthz fail) , `/flip?op=awaken`

1. Add a readiness probe to deployment `probes`:
   HTTP GET `/ready` on port 8080, initial delay 5 seconds, timeout 2 seconds
2. Add a liveness probe to deployment `probes`:
   HTTP GET `/healthz` on port 8080, initial delay 10 seconds, timeout 2 seconds
3. Make sure the application is running and ready
4. Test the liveness probe: call `/flip?op=kill` and confirm OpenShift restarts the
   container (`watch oc get pods -n health-and-readyness`, RESTARTS goes up after ~30-40 s)
EOF
}

probes_app_py() {
  cat <<'PY'
import http.server

healthy = True

class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, code, body):
        data = (body + "\n").encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        global healthy
        path = self.path
        if path.startswith("/flip"):
            if "op=kill" in path:
                healthy = False
                return self.reply(200, "Switched app state to unhealthy...")
            if "op=awaken" in path:
                healthy = True
                return self.reply(200, "Switched app state to healthy...")
            return self.reply(400, "Use /flip?op=kill or /flip?op=awaken")
        if path == "/healthz":
            return self.reply(200, "OK") if healthy else self.reply(500, "ERROR")
        if path == "/ready":
            return self.reply(200, "Ready for service requests...")
        return self.reply(200, "Hello! This is the index page for the app.")

    def log_message(self, *args):
        pass

http.server.ThreadingHTTPServer(("", 8080), Handler).serve_forever()
PY
}

mod_setup() {
  new_project "$REL_NS" || return 1
  probes_app_py > "$MSTATE/app.py"
  oc create configmap probes-app --from-file=app.py="$MSTATE/app.py" -n "$REL_NS" >/dev/null || return 1
  sed "s|@IMG@|$IMG_PYTHON|" <<'YAML' | oc apply -n "$REL_NS" -f - >/dev/null || return 1
apiVersion: apps/v1
kind: Deployment
metadata:
  name: probes
  labels:
    app: probes
spec:
  replicas: 1
  selector:
    matchLabels:
      deployment: probes
  template:
    metadata:
      labels:
        app: probes
        deployment: probes
    spec:
      containers:
      - name: probes
        image: @IMG@
        imagePullPolicy: IfNotPresent
        command: ["python3", "/opt/app/app.py"]
        ports:
        - containerPort: 8080
          protocol: TCP
        volumeMounts:
        - name: app
          mountPath: /opt/app
      volumes:
      - name: app
        configMap:
          name: probes-app
YAML
  oc expose deployment/probes --port 8080 -n "$REL_NS" >/dev/null
  oc expose service/probes -n "$REL_NS" >/dev/null
  wait_deploy "$REL_NS" probes
}

mod_grade() {
  local c='{.spec.template.spec.containers[0]' d=deploy/probes restarts max=0 r
  local hr="oc set probe deployment/probes --readiness --get-url=http://:8080/ready --initial-delay-seconds=5 --timeout-seconds=2"
  local hl="oc set probe deployment/probes --liveness --get-url=http://:8080/healthz --initial-delay-seconds=10 --timeout-seconds=2"
  section "Readiness probe"
  check_eq "Readiness path /ready" "$hr" "$(jp $REL_NS $d "$c.readinessProbe.httpGet.path}")" /ready
  check_eq "Readiness port 8080" "" "$(jp $REL_NS $d "$c.readinessProbe.httpGet.port}")" 8080
  check_eq "Readiness initialDelaySeconds 5" "" "$(jp $REL_NS $d "$c.readinessProbe.initialDelaySeconds}")" 5
  check_eq "Readiness timeoutSeconds 2" "" "$(jp $REL_NS $d "$c.readinessProbe.timeoutSeconds}")" 2
  section "Liveness probe"
  check_eq "Liveness path /healthz" "$hl" "$(jp $REL_NS $d "$c.livenessProbe.httpGet.path}")" /healthz
  check_eq "Liveness port 8080" "" "$(jp $REL_NS $d "$c.livenessProbe.httpGet.port}")" 8080
  check_eq "Liveness initialDelaySeconds 10" "" "$(jp $REL_NS $d "$c.livenessProbe.initialDelaySeconds}")" 10
  check_eq "Liveness timeoutSeconds 2" "" "$(jp $REL_NS $d "$c.livenessProbe.timeoutSeconds}")" 2
  section "Behaviour"
  # the container may have just been restarted by the liveness probe - give it time to become ready
  for r in $(seq 1 15); do [ "$(jp $REL_NS $d '{.status.readyReplicas}')" -ge 1 ] 2>/dev/null && break; sleep 2; done
  check_ge "Deployment probes is ready" "" "$(jp $REL_NS $d '{.status.readyReplicas}')" 1
  restarts=$(oc get pods -n $REL_NS -l deployment=probes -o jsonpath='{range .items[*]}{.status.containerStatuses[0].restartCount}{" "}{end}' 2>/dev/null)
  for r in $restarts; do [ "$r" -gt "$max" ] && max=$r; done
  check_ge "Liveness probe restarted the container after /flip?op=kill" \
    "curl http://probes-health-and-readyness.$(apps_domain)/flip?op=kill  then  watch oc get pods" "$max" 1
}

mod_reset() {
  delete_project "$REL_NS"
}
