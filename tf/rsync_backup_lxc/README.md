# rsync_backup_lxc

Terraform module that creates a Proxmox LXC container provisioned for scheduled rsync backups via systemd timers.

## What it does

1. Generates an ed25519 SSH keypair for the container to authenticate to backup destinations
2. Creates a privileged Proxmox LXC container with NFS mount support
3. Provisions the container via SSH:
   - Installs `rsync`, `nfs-common` and `age`
   - Mounts NFS shares (added to `/etc/fstab`)
   - Writes the generated SSH private key for outbound backup connections
   - Configures SSH client (`StrictHostKeyChecking no`)
   - For each rsync job: writes a backup script, systemd service, and systemd timer
   - Writes exclude files for jobs that define `exclude_patterns`
   - Enables and starts all timers
4. Installs and enables `unattended-upgrades`, with Debian's `-updates` suite, rebooting at `auto_reboot_time` when an upgrade needs it

## Usage

```hcl
module "rsync_backup" {
  source = "git::git@github.com:sarumont/homelab.git//tf/rsync_backup_lxc?ref=main"

  proxmox_node         = "node1"
  hostname             = "rsync-backup"
  ostemplate           = "local:vztmpl/debian-12-standard_12.7-1_amd64.tar.zst"
  ip_address           = "192.168.1.50/24"
  gateway              = "192.168.1.1"
  nameserver           = "192.168.1.1"
  authorized_keys_file = "/path/to/authorized_keys"
  ssh_private_key_file = "~/.ssh/id_ed25519"

  nfs_mounts = [
    {
      server      = "192.168.1.5"
      path        = "/mnt/data/photos"
      mount_point = "/mnt/photos"
    },
  ]

  rsync_jobs = [
    {
      name        = "photos-offsite"
      source      = "/mnt/photos/"
      destination = "backup-host:/backups/photos/"
      flags       = "-a --delete"
      schedule    = "*-*-* 02:00:00"
    },
    {
      name             = "music-offsite"
      source           = "/mnt/music/"
      destination      = "backup-host:/backups/music/"
      flags            = "-rt --delay-updates --chmod=D775,F664"
      schedule         = "*-*-* 03:00:00"
      exclude_patterns = ["tmp", ".cache"]
    },
  ]
}
```

### Encrypted jobs

Set `age_recipients` on a job to copy only ciphertext. Each run:

1. Encrypts source files from the last `age_retention_days` days (default 30) into `/var/lib/rsync-backup/<name>/`, skipping files changed in the last 10 minutes and files or dirs matching `exclude_patterns`. Staged files keep their source's mtime.
2. Drops staged files older than `age_retention_days`, whether or not the source still has them.
3. Rsyncs the staging dir.

With `--delete` in `flags`, the destination holds the same `age_retention_days` window, and a deletion at the source doesn't reach it until the file ages out. Size the container's disk for that window per encrypted job.

In encrypted jobs, `exclude_patterns` are matched against file and directory names by `find -name`, so keep them to plain names or globs without `/`.

```hcl
    {
      name               = "db-offsite"
      source             = "/mnt/db-backups/"
      destination        = "backup-host:/backups/db/"
      flags              = "-a --delete"
      schedule           = "*-*-* 04:00:00"
      age_recipients     = ["age1..."]
      age_retention_days = 30
      exclude_patterns   = ["scratch"]
    },
```

Use X25519 (`age1...`) recipients. Plugin recipients such as `age1yubikey...` need their plugin installed, which this module doesn't do.

The setup script re-runs whenever its rendered content changes, so job changes reach an existing container on the next apply.

## Prerequisites

Download a Debian LXC template on the target Proxmox node:

```bash
pveam update
pveam download local debian-12-standard_12.7-1_amd64.tar.zst
```

## Required providers

This module uses `proxmox`, `tls`, `null`, and `random` providers. When called via Terragrunt, generate the provider blocks in the caller.

## Inputs

| Name | Description | Type | Default |
|------|-------------|------|---------|
| `proxmox_node` | Target Proxmox node | `string` | — |
| `hostname` | Container hostname | `string` | — |
| `ostemplate` | LXC template path | `string` | — |
| `storage_id` | Rootfs storage | `string` | `"local-lvm"` |
| `disk_size` | Rootfs size | `string` | `"4G"` |
| `cores` | CPU cores | `number` | `1` |
| `memory` | RAM in MB | `number` | `256` |
| `ip_address` | Static IP in CIDR | `string` | — |
| `gateway` | Network gateway | `string` | — |
| `nameserver` | DNS server | `string` | — |
| `network_bridge` | Proxmox bridge | `string` | `"vmbr0"` |
| `authorized_keys_file` | Path to public keys file for root SSH access | `string` | — |
| `ssh_private_key_file` | Path to private key for Terraform provisioning | `string` | — |
| `nfs_mounts` | NFS shares to mount (`server`, `path`, `mount_point`) | `list(object)` | — |
| `rsync_jobs` | Backup job definitions (`name`, `source`, `destination`, `flags`, `schedule`, `exclude_patterns`, `push_url`, `age_recipients`) | `list(object)` | — |
| `auto_reboot_time` | `HH:MM` unattended-upgrades reboots at when an upgrade needs it; `null` never reboots | `string` | `null` |

## Outputs

| Name | Description |
|------|-------------|
| `backup_ssh_public_key` | Public key to add to backup destinations |
| `container_ip` | LXC container IP address |

## Post-apply

Add the `backup_ssh_public_key` output to `~/.ssh/authorized_keys` on each backup destination (e.g. NAS, rsync.net).

Verify inside the container:

```bash
# Check NFS mounts
df -h | grep nfs

# Check timers
systemctl list-timers

# Test a job manually
systemctl start photos-offsite.service
```
