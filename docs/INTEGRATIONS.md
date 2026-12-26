# Інтеграції

## Webhook

Вкажіть HTTPS URL і ключ щонайменше 16 символів в налаштуваннях. Запити POST мають JSON payload з version=1, deliveryId, type, occurredAt та event. Типи event.created, event.updated, event.fired, event.acknowledged. Модель event: id, source (local), title, description, notes, startAt, endAt, allDay, status, firedAt, acknowledgedAt, lastAlertAt, updatedAt. Дати UTC ISO8601, необов'язкові поля можуть бути відсутні.

Headers: X-Daybar-Delivery, X-Daybar-Timestamp (Unix seconds), X-Daybar-Signature (sha256=<hex>). HMAC-SHA256 over UTF-8 bytes(timestamp + "." + raw_request_body). Verify before JSON parsing, constant-time compare, timestamp freshness (e.g. 5 min), deduplicate by deliveryId. Receiver must return 2xx. Persistent retries up to 8 failed attempts, exponential backoff; ordering best effort.

## Read API

Enable in settings, copy Bearer token. GET http://127.0.0.1:17379/events/today
Authorization: Bearer YOUR_TOKEN

Returns date (YYYY-MM-DD), timeZone, events array including overlapping events. No CORS, no remote access, no write methods. A Custom GPT Action needs separate authenticated HTTPS infrastructure; do not expose the loopback API directly. A Go wrapper can receive HMAC-signed webhooks and provide authorized limited data to a remote client.
