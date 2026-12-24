resource "helm_release" "kured" {
  name             = "kured"
  repository       = "https://kubereboot.github.io/charts"
  chart            = "kured"
  version          = var.chart_version
  namespace        = "kube-system"
  create_namespace = false

  values = [
    <<EOT
configuration:
  # Reboot nodes that have /var/run/reboot-required (unattended-upgrades),
  # one at a time (concurrency 1, the chart default), every day in the window
  timeZone: "${var.timezone}"
  startTime: "${var.start_time}"
  endTime: "${var.end_time}"
  # No drain timeout and no forced reboot: a drain blocked by a PDB keeps
  # the node cordoned and the lock held until someone steps in
  forceReboot: false
  # Hold the lock this long after the rebooted node is uncordoned, so the
  # next node doesn't reboot while Longhorn is still rebuilding replicas
  lockReleaseDelay: "${var.lock_release_delay}"
EOT
  ]
}
