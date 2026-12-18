# Part 2 — K3s and three simple applications

## What the subject asks

- One VM, created by Vagrant, from the latest stable release of a distribution
  of your choice, with K3s installed in **server** mode.
- The machine name is the login of a team member followed by `S`; here
  `ebennixS`, at `192.168.56.110` on a dedicated network interface.
- Three web applications running in K3s, selected by the HTTP `Host` header:
  - `app1.com` → app1
  - `app2.com` → app2, with **3 replicas**
  - anything else → app3 (the default application)
- The Ingress must be shown to evaluators during the defense.
- Per the submission rules, the part lives in `p2/`, with the `Vagrantfile` at
  its root, scripts in `p2/scripts/` and configuration files in `p2/confs/`.

The distribution is Debian 13, using the libvirt box built by
[`packer-debian-box/`](../packer-debian-box). The box origin and version are
pinned in the `Vagrantfile`; nothing comes from the public box registry.

## How the requirement maps to the files

| Subject requirement | Where it is implemented |
| --- | --- |
| One VM from a stable distribution | `p2/Vagrantfile`: pinned Debian 13 libvirt box built by Packer |
| K3s in **server** mode | `p2/scripts/server.sh`: `INSTALL_K3S_EXEC="server ..."` |
| Three web applications | `p2/confs/app1.yaml`, `app2.yaml`, `app3.yaml` |
| `app1.com` → app1, `app2.com` → app2 | host rules in `p2/confs/ingress.yaml` |
| app2 with 3 replicas | `replicas: 3` in `p2/confs/app2.yaml` |
| Anything else → app3 | the rule without a `host:` in `p2/confs/ingress.yaml` |
| Ingress shown during the defense | `kubectl get/describe ingress apps` (see [Verify](#verify)) |

## Background: the terms this part uses

The subject assumes some Kubernetes vocabulary, and this part is small enough
that every object it creates can be explained. The terms below are ordered from
"what actually runs" to "how a request finds it", so the manifests in `confs/`
read as a story rather than as magic.

### What runs

**Image and container.** A container is one or more ordinary Linux processes
with their own filesystem, network and resource limits, started from a
read-only **image**. It shares the host kernel, so it starts in well under a
second, unlike a VM. The apps use `hashicorp/http-echo:1.0`, an image whose only
job is to answer HTTP with a fixed string.

**Pod.** The smallest unit Kubernetes schedules: one or more containers that
share a network namespace (so an IP and a port space) and volumes. Each app here
is a single-container pod listening on `:8080`. Pods are disposable — Kubernetes
deletes and recreates them freely — so their IPs are not stable and nothing
should address them directly.

**Deployment.** A declaration of desired state: "there should always be N pods
matching this template". Kubernetes keeps a ReplicaSet behind it, which creates
and replaces pods to match. `replicas: 3` on app2 is the whole reason
`kubectl get pods -l app=app2` shows three lines; the subject requires exactly
that. Changing the pod template (image, arguments, ...) starts a rolling update,
which is what `kubectl rollout status` follows.

**Service.** A stable virtual IP and DNS name in front of a *set* of pods chosen
by labels (`selector: app: app1`). Because pods come and go, clients talk to the
Service, never to a pod. The default type, `ClusterIP`, is reachable only from
inside the cluster — that is what the three `appN` Services here are.

### How a request is routed

**Ingress.** A Kubernetes object holding HTTP routing rules from outside the
cluster to Services: match on host and/or path, then forward to a Service port.
It is only data; nothing happens until a controller reads it. That is why the
subject asks for it to be shown: `kubectl describe ingress apps` displays the
rules that are being enforced.

**Ingress controller.** The proxy that watches Ingress objects and rewrites its
own configuration when they change. It runs as a normal Deployment in
`kube-system` (Traefik here), not inside the Kubernetes API server.

**IngressClass.** The name on an Ingress that selects which controller
implements it. K3s's Traefik registers the class `traefik`, hence
`ingressClassName: traefik` in `confs/ingress.yaml`. Without it, a cluster with
several controllers would not know who owns the object.

**Traefik.** The reverse proxy K3s ships as its default Ingress controller. Its
Service requests ports 80 and 443, which ServiceLB publishes on the node;
Traefik reads the Ingress rules and picks a backend Service. Host-specific rules
(`app1.com`, `app2.com`) are more specific than the rule without a host, so they
win for those names and every other host falls through to app3.

**ServiceLB (`svclb`).** On a cloud, `type: LoadBalancer` asks the provider for
an external IP. K3s usually runs on machines without one, so it implements that
Service type itself: for each LoadBalancer Service it runs a tiny `klipper-lb`
pod that binds the node's port with a `hostPort`. Traefik's Service is of that
type, which is how `192.168.56.110:80` reaches the Traefik pod. This is the
`svclb-traefik-...` pod visible in `kubectl get pods -A`; it is expected, not a
leftover.

**Why not expose each app directly?** A `NodePort` per app would work, but each
would need its own port and there would be no host-based routing. One Ingress
gives a single entry point on port 80, lets the rules name the apps by domain,
and keeps the apps' Services private (`ClusterIP`).

### The tooling and the request

**Manifest.** A YAML file that declares objects (`apiVersion`, `kind`,
`metadata`, `spec`). The files in `confs/` are manifests: three Deployments,
three Services and one Ingress.

**kubectl.** The command-line client for the Kubernetes API. It reads the
kubeconfig written by K3s (`/etc/rancher/k3s/k3s.yaml`) for the API address and
credentials; `kubectl apply -f` sends a manifest and the API server reconciles
the cluster towards it. `apply` is idempotent, which is why `apps.sh` can run on
every provision.

**Namespace.** A scope for object names. The apps live in `default` (the
manifests omit `namespace:`), while Traefik and the other K3s add-ons live in
`kube-system`. `kubectl get pods -A` lists every namespace.

**Host header.** In HTTP/1.1 every request carries a `Host:` header naming the
site the client wants; a browser fills it in from the URL. That single header is
what the Ingress matches on. Because `curl -H 'Host: app1.com'` sets it by hand,
no DNS entry or `/etc/hosts` change is needed to test the routing — DNS only
matters for a real browser, where the name must resolve to `192.168.56.110`
before the header can be sent.

**K3s server mode.** K3s is a lightweight Kubernetes distribution. *Server* mode
is the control plane (API server, scheduler, controller manager, an embedded
SQLite datastore) plus the node itself; *agent* mode is a worker that joins a
server with its URL and token. Part 2 needs one server and no agents, and K3s
also bundles the pieces used above: containerd (container runtime), flannel
(pod network), Traefik (Ingress controller) and ServiceLB.

## Topology

```
                         host (libvirt)
        ┌────────────────────────────────────────────┐
        │ virbr1  192.168.121.0/24  management, DHCP │  ens6
        │ virbr2  192.168.56.0/24   part 2, static   │  ens7
        └────────────────────────────────────────────┘
                              │
                     192.168.56.110
                 ebennixS (K3s server, Traefik)
                    │        │        │
                  app1     app2     app3
                         (3 pods)
```

`ens6` is the libvirt management NIC that Vagrant uses for SSH and that gives
the VM its default route. `ens7` is the dedicated NIC, addressed statically.

## How a request reaches an application

With the vocabulary above, one `curl` can be followed through every layer:

```
curl -H 'Host: app1.com' http://192.168.56.110
  │
  ├─ 1. ens7 of ebennixS, TCP port 80
  ├─ 2. svclb-traefik pod (ServiceLB hostPort 80)
  ├─ 3. Traefik pod in kube-system
  ├─ 4. Ingress rule "host: app1.com" → Service app1:80
  └─ 5. app1 Service → app1 pod, port 8080
```

1. The request arrives on the node's dedicated NIC. Nothing in the guest is
   configured to listen on port 80 by hand: K3s's ServiceLB did it.
2. ServiceLB forwards port 80 to Traefik's Service, because Traefik's Service
   has `type: LoadBalancer` and K3s implements that on a bare node.
3. Traefik reads the request's `Host` header and searches the Ingress rules.
4. `Host: app1.com` matches the host rule for app1, so Traefik proxies to the
   `app1` Service.
5. The Service picks one of the pods behind it and forwards to port 8080, where
   `http-echo` answers `app1`.

A request with any other host — `app3.com`, an IP, no `Host` at all — matches no
host rule and falls through to the catch-all rule, so it reaches app3. That
default rule is what the subject calls "app3 is the default application".

## Files

| File | Role |
| --- | --- |
| [`p2/Vagrantfile`](../p2/Vagrantfile) | machine, box origin, NIC, provisioners |
| [`p2/scripts/server.sh`](../p2/scripts/server.sh) | K3s server install and readiness wait |
| [`p2/scripts/apps.sh`](../p2/scripts/apps.sh) | applies the manifests and waits for rollouts |
| [`p2/confs/app1.yaml`](../p2/confs/app1.yaml) | app1 Deployment + Service |
| [`p2/confs/app2.yaml`](../p2/confs/app2.yaml) | app2 Deployment (3 replicas) + Service |
| [`p2/confs/app3.yaml`](../p2/confs/app3.yaml) | app3 Deployment + Service |
| [`p2/confs/ingress.yaml`](../p2/confs/ingress.yaml) | host-based routing and the default app3 rule |
| [`.env`](../.env) | sops-encrypted `K3S_TOKEN`, shared with Part 1 |
| `.env.local` (optional, gitignored) | plaintext override for local runs without the age key |

## Where the address comes from

`private_network, ip:` asks Vagrant for the address. vagrant-libvirt adds the
NIC to the libvirt network, then Vagrant's Debian guest capability writes the
static configuration into the guest during `up`:

```ini
# /etc/systemd/network/50-vagrant-ens7.network
[Match]
Name=ens7
[Network]
DHCP=no
Address=192.168.56.110/24
```

`50-` sorts before the box's `99-dhcp-all.network`, so it wins for `ens7` only;
`ens6` keeps its DHCP lease. `DHCP=no` also avoids a second default route
through the dedicated network. `server.sh` waits for the address before
installing K3s and does not duplicate the configuration.

## Secrets

The K3s token is a secret: anyone who has it can join the cluster. The
canonical copy lives in `.env` at the repository root, in dotenv format,
encrypted with sops + age. `.sops.yaml` records the age recipient; the matching
private key stays outside the repository (`~/.config/sops/age/keys.txt`).

For the commands that can provision (`up`, `provision`, `reload --provision`),
`p2/Vagrantfile` resolves the token in this order:

1. `.env.local` at the repository root, when present: a plaintext dotenv file,
   gitignored, for local or mock runs without the age key.
2. `.env`, decrypted with `sops` when it is sops-encrypted.

The resulting `K3S_TOKEN` is passed to `server.sh` as a provisioner environment
variable. It is never uploaded to the guest nor written to a tracked file.
`vagrant destroy`, `ssh`, `status` and similar commands need neither file.

```bash
# local/mock run without the sops key (gitignored)
printf 'K3S_TOKEN=%s\n' "$(openssl rand -hex 16)" > .env.local
chmod 600 .env.local

# shared encrypted secret (requires the age key)
make secrets                    # edit K3S_TOKEN (re-encrypts on save)
make secrets-check              # before committing
```

Without the repository's age key, [`.env.template`](../.env.template) documents
both paths: creating `.env.local`, or replacing the recipient and encrypting a
fresh `.env`. Never commit a plaintext `.env` or `.env.local`.

## Provisioning order

1. Vagrant writes `/etc/systemd/network/50-vagrant-ens7.network` and restarts
   `systemd-networkd`, so `ens7` already has `192.168.56.110`.
2. The `file` provisioner uploads `p2/confs/` to `/home/vagrant/p2-confs`.
3. `scripts/server.sh` runs as root with `K3S_TOKEN` in its environment:
   it waits for the address, installs K3s once (guarded on
   `/etc/systemd/system/k3s.service`) and waits for the node to be `Ready`.
4. `scripts/apps.sh` applies `/home/vagrant/p2-confs/` with `kubectl apply`
   and waits for the three Deployments to roll out.

The server installs K3s with:

```
server --node-ip=192.168.56.110 --advertise-address=192.168.56.110
       --tls-san=192.168.56.110 --flannel-iface=ens7
       --write-kubeconfig-mode=644 --token=<token>
```

`--node-ip` makes the node register as `192.168.56.110` instead of the
management address, `--flannel-iface=ens7` keeps pod traffic on the dedicated
network, and `--write-kubeconfig-mode=644` keeps `kubectl` usable as `vagrant`
(k3s's kubectl always reads `/etc/rancher/k3s/k3s.yaml`, mode 600 by default).

The manifests are the objects described in
[the background section](#background-the-terms-this-part-uses): three
Deployments with their Services, plus one Ingress implemented by K3s's Traefik
controller. `confs/ingress.yaml` holds both the host rules and the catch-all,
and the image is pinned so the lab does not change underfoot.

## Verify

```bash
make PART=p2 up
make PART=p2 ssh
```

Inside `ebennixS`:

```bash
kubectl get nodes -o wide
kubectl get deploy,pods,svc,ingress
kubectl get pods -l app=app2              # exactly 3 Running pods
kubectl describe ingress apps             # show this during the defense
```

From the host, exercise the Ingress by hostname (no DNS changes needed):

```bash
curl -s -H 'Host: app1.com' http://192.168.56.110   # app1
curl -s -H 'Host: app2.com' http://192.168.56.110   # app2
curl -s -H 'Host: app3.com' http://192.168.56.110   # app3
curl -s http://192.168.56.110                        # app3 (default)
```

`curl --resolve app1.com:80:192.168.56.110 http://app1.com` gives the same
result as a browser with an `/etc/hosts` entry.

The K3s install is guarded on its systemd unit, so `make PART=p2 provision` does
not restart a working cluster; it re-applies the manifests and waits for the
Deployments. Changing the K3s flags needs `make PART=p2 destroy` first.

## What to show during the defense

The subject asks for the Ingress to be visible, so lead with it and let each
command demonstrate one concept from the background section:

```bash
kubectl get nodes -o wide              # one Ready server, INTERNAL-IP .110
kubectl get deploy                     # app1 1/1, app2 3/3, app3 1/1
kubectl get pods -l app=app2           # three separate pods, not one
kubectl get svc                        # ClusterIP only: not exposed directly
kubectl get ingress apps               # class traefik, hosts app1.com/app2.com
kubectl describe ingress apps          # the rules being enforced
```

Then, from the host, show that the rules actually route:

```bash
curl -s -H 'Host: app1.com' http://192.168.56.110     # app1
curl -s -H 'Host: app2.com' http://192.168.56.110     # app2
curl -s http://192.168.56.110                          # app3 (catch-all)
```

A useful sentence for the defense: the three apps are `ClusterIP` Services, so
they are not reachable from outside on their own; the only public entry point is
Traefik on port 80, which chooses the backend from the HTTP `Host` header, and
app2 answers from three pods because its Deployment has `replicas: 3`.

Each part is a standalone Vagrant environment. Use `PART=p2` to select this one;
`make up` defaults to Part 1.

## References

- Kubernetes: Ingress, Services and Deployments.
  https://kubernetes.io/docs/concepts/services-networking/ingress/
  https://kubernetes.io/docs/concepts/services-networking/service/
  https://kubernetes.io/docs/concepts/workloads/controllers/deployment/
- Traefik as a Kubernetes Ingress provider.
  https://doc.traefik.io/traefik/providers/kubernetes-ingress/
- K3s networking services, including ServiceLB.
  https://docs.k3s.io/networking/networking-services
- `hashicorp/http-echo`, the demo image used by the apps.
  https://github.com/hashicorp/http-echo
