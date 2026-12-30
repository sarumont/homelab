Terraform modules useful for a (my) homelab.

# Modules
## base

This contains basic k8s setup including:

- MetalLB
- nginx ingress
- `cert-manager`
- NFS PVC config
- a Hello World app to test HTTP ingress
- `node-feature-discovery` (NFD)

## pihole

Pihole in k8s. DHCP is disabled in this implementation, as I am assuming that there is a router somewhere performing DHCP services (does anyone use Pihole's DHCP?).

Note that this is designed to be lights-out, but you cannot manage adlists from the config anymore. Instead, you [must use the UI](https://discourse.pi-hole.net/t/how-to-update-adlists-from-adlists-list-file/38370). I use several from [firebog.net]():

    https://raw.githubusercontent.com/DandelionSprout/adfilt/master/Alternate%20versions%20Anti-Malware%20List/AntiMalwareHosts.txt
    https://v.firebog.net/hosts/Easyprivacy.txt
    https://v.firebog.net/hosts/AdguardDNS.txt
    https://raw.githubusercontent.com/PolishFiltersTeam/KADhosts/master/KADhosts.txt

## intel_gpu

Module enabling detecting and allocating Intel GPUs as schedulable resources in your cluster. This is useful for hardware decoding.

## Plex

Module to deploy Plex Media Server, mounting media libraries via NFS.

## longhorn

Longhorn with two StorageClasses: `longhorn` (2 replicas) and `longhorn-single` (1 replica, `strict-local`, for workloads such as CNPG that replicate themselves). Both use `Retain`. Expects every node's `/var/lib/longhorn` on a dedicated disk: set `longhorn_disk_size` on the `proxmox_k3s_cluster` node pools when the nodes are created. Only 10% of that disk is reserved, so a node without one would have Longhorn fill its root disk.

Node drain policy is `allow-if-replica-is-stopped`, so drains for reboots don't block on `longhorn-single` volumes. Replacing a node's VM deletes its Longhorn disk: before rebuilding a node, make sure every volume is `healthy` (a full replica on another node), and that self-replicating workloads on `longhorn-single` have an instance elsewhere.

## uptimekuma_notifications

Uptime Kuma notification channels: Home Assistant (a `notify` service, e.g. the mobile app) as the main one, and email as the fallback. Email is attached only to an HTTP monitor on Home Assistant itself, so you still hear about it when the main channel is down. Pass `home_assistant_notification_id` to `uptimekuma_push_monitors`' `notification_ids`. Secrets are write-only and never stored in state (needs OpenTofu 1.11+).

## kured

[kured](https://kured.dev) in `kube-system`. It reboots nodes that have `/var/run/reboot-required` (written by unattended-upgrades), one node at a time, every day between `start_time` and `end_time` in `timezone`. Each node is cordoned and drained before its reboot.

- No drain timeout and no forced reboot. If a PodDisruptionBudget blocks the drain (for example a single-instance CNPG cluster), the node stays cordoned and kured keeps the lock until someone fixes it. The drain doesn't stop at `end_time`.
- After the rebooted node is uncordoned, kured keeps the lock for `lock_release_delay` (default `1h`). That gives Longhorn time to rebuild replicas before the next node reboots.

## system_upgrade_controller

[system-upgrade-controller](https://github.com/rancher/system-upgrade-controller) (release manifests) and a `k3s-server` Plan that upgrades every server node to `k3s_version` in place, one node at a time: cordon, drain (PDBs respected), swap the k3s binary, restart k3s. Keep `k3s_version` equal to `proxmox_k3s_cluster`'s, which pins what new nodes install. Downgrades fail the Plan; don't skip minor versions.

The job drains before it compares binaries, so creating the Plan at the running version still drains each node once (without restarting k3s). Apply it in a quiet window.

It doesn't share `kured`'s lock: if kured drains one node while the Plan drains the other, both are cordoned. Apply outside kured's reboot window, with no node already `SchedulingDisabled`.

# Usage

My (private) IaC repo looks something like this:

    /
      site1/
        base/
          terragrunt.hcl
        pihole/
          terragrunt.hcl
        ...
        common.hcl
        terragrunt.hcl
      site2/
        ...
    .envrc

This contains local config (IPs, etc.) and secrets (in my `.envrc` - for accessing S3 for the Terraform state).

# Notes

I started down the path of using NFS for the default `storageClass`, but that is problematic when applications use SQLite underneath. I have since settled on using local storage for the default PVCs. To prevent data loss in this scenario, I attempt to:

1. drive everything I can from the Terragrunt configuration. Since this is in a (separate) git repo, it is backed up and replicated and can easily be used to rebuild the cluster
1. optionally use NFS where SQLite isn't a factor
1. back up important things via external means (i.e. - database backups, etc.)

This allows me to use node-local storage for the pod PVCs, NFS for shared resources (i.e. Plex libraries), and avoid problems with SQLite over NFS.

In your `infra` repo, the K8s and DNSimple providers must be configured.
