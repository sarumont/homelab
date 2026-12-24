# Home Assistant is the main channel. Email is only for "Home Assistant is
# down", when the main channel can't deliver.

resource "uptimekuma_notification_homeassistant" "home_assistant" {
  name                 = "Home Assistant"
  home_assistant_url   = var.home_assistant_url
  notification_service = var.home_assistant_notify_service

  # Write-only: the token never lands in plan or state. Changing the
  # version re-sends it.
  long_lived_access_token_wo         = var.home_assistant_token
  long_lived_access_token_wo_version = var.home_assistant_token_version
}

resource "uptimekuma_notification_smtp" "email" {
  name = "Email"

  host     = var.smtp_host
  port     = var.smtp_port
  secure   = false # STARTTLS on 587
  username = var.smtp_username
  from     = var.email_from
  to       = var.email_to

  password_wo         = var.smtp_password
  password_wo_version = var.smtp_password_version
}

resource "uptimekuma_monitor_http" "home_assistant" {
  name             = "Home Assistant"
  url              = var.home_assistant_url
  interval         = 60
  max_retries      = 3
  retry_interval   = 60
  active           = true
  notification_ids = [uptimekuma_notification_smtp.email.id]
}
