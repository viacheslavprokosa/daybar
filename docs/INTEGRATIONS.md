# Integration contracts

## Outbound webhooks

Configure an HTTPS receiver and a random secret (at least 16 characters, preferably 32+ random bytes). Example generation on the Mac:

```bash
openssl rand -hex 32
```

POST content type `application/json`:

```json
{
  "version": 1,
  "deliveryId": "08562e0a-5cd5-4e52-a16b-b02fefd8318d",
  "type": "event.fired",
  "occurredAt": "2026-12-26T09:00:00.000Z",
  "event": {
    "id": "google:example-instance",
    "source": "google",
    "title": "Team meeting",
    "description": "",
    "notes": "Prepare questions",
    "startAt": "2026-12-26T09:00:00.000Z",
    "endAt": "2026-12-26T10:00:00.000Z",
    "allDay": false,
    "status": "fired",
    "firedAt": "2026-12-26T09:00:00.000Z",
    "acknowledgedAt": null,
    "lastAlertAt": "2026-12-26T09:00:00.000Z",
    "updatedAt": "2026-12-26T09:00:00.000Z"
  }
}
```

Types: `event.created`, `event.updated`, `event.fired`, `event.acknowledged`. First fire only; retries/repeat alerts do not generate another event.fired. Local deletion and Google snapshot removal currently do not emit a deletion webhook (not part of MVP contract).

Headers:
- `X-Daybar-Delivery`: stable deliveryId for deduplication
- `X-Daybar-Timestamp`: current attempt Unix seconds
- `X-Daybar-Signature`: `sha256=<hex>`

HMAC input = UTF-8 bytes of `timestamp + "." + raw_request_body`. Do not reserialize JSON before verifying. Check timestamp freshness (e.g. 5 minutes with synchronized server clock), compare in constant time, and deduplicate by deliveryId in your database. Acknowledge successful deliveries with HTTP 2xx. Ordering is best effort; receiver must handle out-of-order calls and duplicates.

Node.js verifier example (call before JSON parsing):

```ts
import { createHmac, timingSafeEqual } from "node:crypto";
export function verify(secret: string, raw: Buffer, timestamp: string, signature: string) {
  const skew = Math.abs(Date.now() / 1000 - Number(timestamp));
  if (!/^\d+$/.test(timestamp) || !Number.isFinite(skew) || skew > 300) return false;
  const calculated = "sha256=" + createHmac("sha256", secret)
    .update(timestamp + ".", "utf8").update(raw).digest("hex");
  const a = Buffer.from(calculated);
  const b = Buffer.from(signature);
  return a.length === b.length && timingSafeEqual(a, b);
}
```

No redirects. Timeout 10 seconds. Persistent retries after failures: 30s, 60s, 120s, 240s, etc. Worker polls every 15s, so actual delay may be longer. Max 8 failures per delivery; failed/dead records are retained, but MVP has no outbox inspection UI. HTTPS URL and HMAC secret changes cancel outstanding deliveries. Changes recorded before webhooks were enabled are not retroactively sent. Payload data is private — use only a trusted receiver.

## Local read API

Enable in Settings → Локальний read API. Click "Копіювати токен". Example:

```bash
read -s DAYBAR_TOKEN
curl -sS -H "Authorization: Bearer ${DAYBAR_TOKEN}" \
  http://127.0.0.1:17379/events/today
unset DAYBAR_TOKEN
```

Response: `{ "date": "YYYY-MM-DD", "timeZone": "Europe/Berlin", "events": PlannerEvent[] }`, with the same event model as above. Includes overlapping timed/all-day active events for today's local calendar date. No write endpoints, no CORS. Server binds only to 127.0.0.1. Token can be rotated in Settings. Missing/invalid token returns 401.

## Custom GPT / external clients

A cloud-hosted GPT Action cannot call an endpoint on your private Mac via 127.0.0.1. Do not expose the port directly or disable auth. Recommended:
1. A small independently hosted HTTPS API (Go, for example), with authentication, known client identity, TLS, rate limits and authorization.
2. Configure Daybar's signed outbound webhook to that service. The service validates HMAC/timestamps, deduplicates deliveryId, persists only intended event data, and exposes a secure read endpoint.
3. Define an OpenAPI GET action for the **remote** read endpoint, not for your Mac.
4. Decide retention, consent, deletion, and data minimization before hosting personal schedule data. As an alternative, build a strictly local wrapper for local tools.

A hosted wrapper is not part of this MVP. No public remote server is deployed.
