output "home_assistant_notification_id" {
  description = "ID of the Home Assistant notification, for monitors' notification_ids."
  value       = uptimekuma_notification_homeassistant.home_assistant.id
}

output "email_notification_id" {
  description = "ID of the email notification."
  value       = uptimekuma_notification_smtp.email.id
}
