# Lab 02 – Kubernetes operations

Deploys the demo app from Lab 01 to a local 3-node [kind](https://kind.sigs.k8s.io/) cluster, using the patterns expected in production.

| Skill | Where |
|---|---|
| Deployments, Services, ConfigMaps, Secrets, Kustomize | `manifests/` |
| Zero-downtime rolling updates and rollback | `deployment.yaml` (`maxUnavailable: 0`) |
| Health probes (readiness and liveness) | `deployment.yaml` |
| Resource requests and limits, autoscaling (HPA) | `deployment.yaml`, `hpa.yaml` |
| High availability: spreading replicas across nodes, PodDisruptionBudget | `deployment.yaml`, `pdb.yaml` |
| Pod security: non-root, read-only root filesystem, dropped capabilities, restricted PSS | `namespace.yaml`, `deployment.yaml` |
| Network isolation | `networkpolicy.yaml` |

## Run it

Needs Docker, [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) and `kubectl`.

```bash
# 1. Build the app image (from the repo root) and create the cluster
docker build -t cloud-ops-lab/app:1.0.0 01-observability-stack/app
kind create cluster --config 02-kubernetes/kind-cluster.yaml
kind load docker-image cloud-ops-lab/app:1.0.0 --name cloud-ops-lab

# 2. metrics-server, so the HPA has CPU metrics (kind needs --kubelet-insecure-tls)
kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
kubectl -n kube-system patch deployment metrics-server --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'

# 3. Deploy
kubectl apply -k 02-kubernetes/manifests
kubectl -n cloud-ops-lab rollout status deployment/demo-app
kubectl -n cloud-ops-lab get pods -o wide        # pods spread across the worker nodes

# 4. Reach the service
kubectl -n cloud-ops-lab port-forward svc/demo-app 8081:80
curl -s localhost:8081/ ; curl -s localhost:8081/healthz
```

Delete everything with `kind delete cluster --name cloud-ops-lab`.

## Exercises

1. **Self-healing.** Delete a pod with `kubectl -n cloud-ops-lab delete pod <name>` and watch the ReplicaSet replace it (`kubectl get pods -w`).
2. **Rolling update with zero downtime.** In one terminal, keep curling through the port-forward. In another:
   ```bash
   docker build -t cloud-ops-lab/app:1.1.0 01-observability-stack/app
   kind load docker-image cloud-ops-lab/app:1.1.0 --name cloud-ops-lab
   kubectl -n cloud-ops-lab set image deployment/demo-app app=cloud-ops-lab/app:1.1.0
   kubectl -n cloud-ops-lab rollout status deployment/demo-app
   ```
3. **Bad release and rollback.** Deploy an image tag that does not exist:
   ```bash
   kubectl -n cloud-ops-lab set image deployment/demo-app app=cloud-ops-lab/app:9.9.9
   kubectl -n cloud-ops-lab get pods                     # ImagePullBackOff / ErrImagePull
   kubectl -n cloud-ops-lab describe pod <new-pod>       # read the Events section
   kubectl -n cloud-ops-lab rollout history deployment/demo-app
   kubectl -n cloud-ops-lab rollout undo deployment/demo-app
   ```
   Because `maxUnavailable: 0`, the old pods keep serving traffic the whole time.
4. **Config change.** Edit `ERROR_RATE` in `configmap.yaml`, re-apply, then run `kubectl rollout restart deployment/demo-app`. Environment variables from a ConfigMap are only read at pod start.
5. **Node maintenance.** `kubectl drain cloud-ops-lab-worker --ignore-daemonsets --delete-emptydir-data`. The PodDisruptionBudget keeps at least 2 pods running. Afterwards, `kubectl uncordon cloud-ops-lab-worker`.
6. **Autoscaling.** Generate load, then watch `kubectl -n cloud-ops-lab get hpa -w`:
   ```bash
   kubectl -n cloud-ops-lab run load --rm -it --image=busybox:1.36 --restart=Never -- \
     /bin/sh -c "while true; do wget -q -O- http://demo-app/ >/dev/null; done"
   ```
   The load pod may be refused by the restricted Pod Security Standard. If so, read the error and run it in the `default` namespace against `http://demo-app.cloud-ops-lab.svc/`. Seeing why it was refused is part of the exercise.

## Troubleshooting cheat sheet

```bash
kubectl -n cloud-ops-lab get events --sort-by=.lastTimestamp
kubectl -n cloud-ops-lab describe pod <pod>
kubectl -n cloud-ops-lab logs <pod> --previous      # logs from the crashed container
kubectl -n cloud-ops-lab top pods                    # needs metrics-server
kubectl -n cloud-ops-lab get endpoints demo-app      # empty = no ready pods behind the Service
```
