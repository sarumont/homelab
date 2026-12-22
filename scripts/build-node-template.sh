#!/bin/bash
#
# Build a Proxmox VM template from the latest Ubuntu cloud image, with guest tools installed.
#
# Usage: build-node-template.sh <vmid> <codename> <version>
#   e.g. build-node-template.sh 9003 resolute 2604
#
# Run as root on a Proxmox host, or pipe it there from your workstation:
#   ssh root@<pve-host> bash -s -- 9003 resolute 2604 < scripts/build-node-template.sh
#

set -euo pipefail

# must be file-based storage: the disk path below does not apply to LVM
TEMPLATE_STORAGE=templates

# wrapped in a function so bash reads the whole script before running any of it. Otherwise,
# commands which read stdin could swallow the rest of the script when it is piped over ssh.
main() {
    if [[ $# -ne 3 ]]; then
        echo "Usage: build-node-template.sh <vmid> <codename> <version>" >&2
        exit 1
    fi

    local vmid=$1 codename=$2 version=$3
    local image=${codename}-server-cloudimg-amd64.img

    # fails if the VMID is in use anywhere in the cluster
    pvesh get /cluster/nextid --vmid "$vmid" > /dev/null

    if ! command -v virt-customize > /dev/null; then
        apt-get update
        apt-get install -y libguestfs-tools
    fi

    # /tmp may be RAM-backed, so keep the image out of it
    workdir=$(mktemp -d -p /var/tmp)
    trap 'rm -rf "$workdir"' EXIT
    cd "$workdir"

    wget -nv "https://cloud-images.ubuntu.com/${codename}/current/${image}"

    virt-customize -a "$image" \
        --install qemu-guest-agent,nfs-common \
        --run-command 'systemctl enable qemu-guest-agent.service'

    qm create "$vmid" --name "ubuntu-${version}-cloudinit-guesttools" --memory 1024 --net0 virtio,bridge=vmbr0
    qm importdisk "$vmid" "$image" "$TEMPLATE_STORAGE"
    qm set "$vmid" --scsihw virtio-scsi-pci --scsi0 "${TEMPLATE_STORAGE}:${vmid}/vm-${vmid}-disk-0.raw"
    qm set "$vmid" --ide2 "${TEMPLATE_STORAGE}:cloudinit"
    qm set "$vmid" --boot c --bootdisk scsi0
    qm set "$vmid" --serial0 socket --vga serial0
    qm set "$vmid" --ipconfig0 ip=dhcp
    qm set "$vmid" --agent enabled=1
    # no resize: keep the disk at the image's size. Clones set their own disk size, and the
    # provider can't shrink a cloned disk (it swaps in a blank one), so a bigger template
    # breaks every VM sized below it
    qm template "$vmid"
}

main "$@"
