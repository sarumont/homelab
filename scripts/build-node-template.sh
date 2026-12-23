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

# Wait for any one routable link, not every netplan-named one. cloud-init's eth0..N rename can
# fail ("busy") on first boot, leaving ens18..; netplan's wait-online then waits on names that
# never appear and times out after 2 minutes. 99- sorts after netplan's 10-netplan*.conf.
WAIT_ONLINE_DROPIN_DIR=/etc/systemd/system/systemd-networkd-wait-online.service.d
WAIT_ONLINE_DROPIN=$'[Service]\nExecStart=\nExecStart=/usr/lib/systemd/systemd-networkd-wait-online --any -o routable --timeout=30\n'

# Keep networking out of the initramfs. The stock dracut initrd runs systemd-networkd with
# zzzz-dracut-default.network (DHCP on every NIC), so the links are up before cloud-init's rename,
# which then fails ("busy"); netplan's Name=eth0 configs never match and the node keeps its DHCP
# leases instead of its static IPs. Root is local, so the initrd needs no network. dyn-netconf
# writes the DHCP config; iscsi and nfs (network root) need the network modules, so they go too.
DRACUT_NO_NETWORK=$'omit_dracutmodules+=" dyn-netconf systemd-networkd network network-legacy network-manager iscsi nfs "\n'
# The image's root fs has too little free space for dracut's staging dir, so stage in a tmpfs.
DRACUT_REGENERATE='mkdir -p /run/dracut-tmp && mount -t tmpfs -o size=1G tmpfs /run/dracut-tmp && { dracut --force --no-hostonly --tmpdir /run/dracut-tmp --regenerate-all; rc=$?; umount /run/dracut-tmp; exit $rc; }'
# fail the build if any regenerated initrd still ships networkd
DRACUT_CHECK='for f in /boot/initrd.img-*; do lsinitrd "$f" > /tmp/initrd.lst || exit 1; if grep -q "systemd/systemd-networkd$" /tmp/initrd.lst; then echo "$f still has networkd" >&2; exit 1; fi; done'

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

    # extra appliance memory for the dracut tmpfs below
    virt-customize -a "$image" --memsize 2048 \
        --install qemu-guest-agent,nfs-common \
        --run-command 'systemctl enable qemu-guest-agent.service' \
        --mkdir "$WAIT_ONLINE_DROPIN_DIR" \
        --write "${WAIT_ONLINE_DROPIN_DIR}/99-any.conf:${WAIT_ONLINE_DROPIN}" \
        --write "/etc/dracut.conf.d/90-no-network.conf:${DRACUT_NO_NETWORK}" \
        --run-command "$DRACUT_REGENERATE" \
        --run-command "$DRACUT_CHECK"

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
