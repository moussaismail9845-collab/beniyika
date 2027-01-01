# Opt-in WhatsApp ready messages

This component is off by default. Flutter never receives Meta credentials. The Node job uses the official WhatsApp Cloud API. There is no scheduler or credential provisioned by this repository.

## Before enabling a wash

1. Apply and test the three review migrations in chronological order on staging. Deploy the matching web build after the database. Retain the existing GitHub Pages preparation step so the offline worker includes that release's assets.
2. Verify the business phone number in Meta and obtain an approved **utility** template for the car-ready event. This implementation expects a fixed text template with no parameters, one language and a Turkish mobile number. Do not use it for marketing. Confirm that the account can send real WhatsApp messages to the approved test destination.
3. Use a trusted server or managed job runner with Node 22 or later. Configure one job per approved wash. Use a private secret store. Keep secrets out of Git, browser code, shell history and logs.
4. Set the following environment variables for each worker.

| Variable | Purpose |
|---|---|
| SUPABASE_URL | Hosted project HTTPS origin |
| SUPABASE_SERVICE_ROLE_KEY | Privileged server-side database API credential for this project |
| WA_WASH_ID | Wash UUID authorized for this sender |
| WA_PHONE_NUMBER_ID | Matching Meta phone number ID |
| WA_TOKEN | Restricted Meta access token with WhatsApp messaging permission |
| WA_GRAPH_VERSION | Supported Graph API version for the account, including the leading v |
| WA_READY_TEMPLATE | Approved template name |
| WA_TEMPLATE_LANGUAGE | Exact approved language code |

5. Run `node tools/notifications/ready.mjs` on the trusted server every minute. Check its exit status. After validating the sender and wash pairing, a trusted database operator can provision the private channel with a parameterized statement.

```sql
INSERT INTO beniyika_private.ready_channels(wash_id, enabled)
VALUES ($1, true)
ON CONFLICT (wash_id) DO UPDATE SET enabled=EXCLUDED.enabled;
```

6. In the owner dashboard open a waiting or washing visit. Only check the consent box after the customer explicitly agrees to **one** readiness notice to the displayed number. Uncheck to revoke before readiness. The consent record binds the owner, exact phone, visit and timestamp. The manual WhatsApp button remains available, and selecting it suppresses the automatic job. Network access is required for consent and manual sending.

## Recovery

Switch the channel to disabled and stop the runner to pause dispatch. Work is eligible for 15 minutes after the server records readiness and only while the car remains ready. A committed database transaction and a row lock ensure that concurrent workers cannot claim the same job twice. A provider acceptance ID does not prove delivery. A failed request, an unknown response or a stuck sending state requires manual reconciliation with Meta. Never blindly retry. Recheck the customer consent, channel and delivery status before any manual follow-up. A phone number is cleared from the job at claim or revocation. Review unclaimed stale jobs and the retention policy before commercial use.

The synthetic provider tests run with `node --test test/web/ready.test.cjs` and never contact Meta.
