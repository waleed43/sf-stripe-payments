# Stripe Payments for Salesforce

> **Portfolio project.** This is a demo build by Waleed Rafique. It is not client work and makes no claims about real-world results.

From an **Opportunity** or **Invoice**, a sales rep clicks one button to get a **Stripe Checkout** payment link. When the customer pays, Stripe calls a **signed webhook** on a Salesforce Site. Apex verifies the HMAC signature, marks the invoice as paid and publishes a **Platform Event**, so the record page updates live without a refresh.

## Demo video

[![Demo of sf-stripe-payments](docs/demo/demo.gif)](docs/demo/demo.mp4)

Click the preview to open the full 48 s walkthrough with English voiceover ([`docs/demo/demo.mp4`](docs/demo/demo.mp4); [transcript](docs/demo/narration.md)), recorded in a Salesforce Developer Edition org with clearly fake "Demo" data. A Paid and a Draft invoice, then a **simulated** Stripe result (an Apex script updates the invoice and publishes the Platform Event) that the component picks up live. No real Stripe key is set and no real payment is made.

## The problem

Teams that sell in Salesforce often take payment somewhere else. Reps email invoices by hand, finance checks the Stripe dashboard, and someone copies "paid" back into the CRM days later. Payment status is never trusted, because it is never live.

## Features

- **Checkout Session from a record:** `StripeCheckoutService` builds a Checkout Session from an Opportunity (it creates an `Invoice__c`) or from an existing `Invoice__c`.
- **No secrets in code:**
  - The `Stripe_API` **Named Credential** points at `https://api.stripe.com`.
  - The `Stripe` **External Credential** injects `Authorization: Bearer <secret key>`.
  - The webhook signing secret is entered in a protected custom setting in Setup and is never committed.
- **Callout-then-DML ordering:** for Opportunities the invoice is inserted _after_ Stripe answers, so there are no "uncommitted work pending" errors.
- **Idempotency-Key** header on session creation, and support for **zero-decimal currencies** (JPY, KRW and others) when converting to minor units.
- **Apex REST webhook** (`/services/apexrest/stripe/webhook`):
  - Verifies the `Stripe-Signature` header: HMAC-SHA256 over `timestamp.payload`, constant-time comparison, and any `v1` signature accepted, which supports secret rolling.
  - **Replay protection** with a 5-minute timestamp tolerance.
  - Handles `checkout.session.completed`, `async_payment_succeeded`, `async_payment_failed` and `expired`.
  - **Duplicate-event protection** (`Last_Stripe_Event_Id__c`). A paid invoice is never downgraded.
  - Returns 400 for a bad signature, 200 for ignored events (so Stripe stops retrying) and 500 for processing errors (so Stripe retries).
- **Platform Event `Payment_Status__e`** (published after commit). The LWC subscribes with `lightning/empApi`, and Flows or other systems can subscribe too.
- **LWC `stripePayment`** for Opportunity and Invoice record pages: create link, open, copy, colour-coded status, and live updates.
- **Tests:**
  - `HttpCalloutMock` tests for session creation and Stripe errors
  - Webhook tests with real HMAC signatures for valid, tampered, stale, missing, rolled-secret, duplicate and downgrade cases
  - Jest tests for the LWC, including empApi

## Architecture

```mermaid
sequenceDiagram
    autonumber
    actor Rep as Sales rep
    participant LWC as stripePayment LWC
    participant Apex as StripeCheckoutService
    participant NC as Named Credential<br/>Stripe_API + External Credential
    participant Stripe
    actor Customer
    participant Site as Salesforce Site<br/>/services/apexrest/stripe/webhook
    participant WH as StripeWebhookService
    participant PE as Payment_Status__e

    Rep->>LWC: Create Stripe checkout link
    LWC->>Apex: createCheckout(recordId)
    Apex->>NC: POST callout:Stripe_API/v1/checkout/sessions
    NC->>Stripe: + Authorization: Bearer sk_...
    Stripe-->>Apex: { id: cs_..., url }
    Apex->>Apex: insert/update Invoice__c (Link Sent)
    Apex-->>LWC: checkout URL
    Rep->>Customer: sends link
    Customer->>Stripe: pays
    Stripe->>Site: checkout.session.completed + Stripe-Signature
    Site->>WH: verify HMAC + timestamp
    WH->>WH: Invoice__c = Paid (idempotent)
    WH->>PE: EventBus.publish
    PE-->>LWC: empApi message → refresh + toast
```

## Project structure

```
force-app/main/default
├── classes
│   ├── StripeClient.cls               # form-encoded REST client, minor units, errors
│   ├── StripeCheckoutService.cls      # Opportunity/Invoice → Checkout Session
│   ├── StripeCheckoutController.cls   # LWC: getPaymentState (cacheable), createCheckout
│   ├── StripeWebhookResource.cls      # @RestResource /stripe/webhook (Site guest user)
│   ├── StripeWebhookService.cls       # signature verification + event handling
│   ├── PaymentEventPublisher.cls      # EventBus.publish(Payment_Status__e)
│   ├── StripeSettings.cls             # reads Stripe_Settings__c
│   └── *Test.cls, StripeCalloutMock.cls, TestUserFactory.cls
├── lwc/stripePayment                  # record page component + Jest tests
├── objects/Invoice__c                 # invoice + Stripe ids, status, URL
├── objects/Payment_Status__e          # platform event
├── objects/Stripe_Settings__c         # protected hierarchy custom setting (values set in Setup)
├── externalCredentials/Stripe
├── namedCredentials/Stripe_API
└── permissionsets/Stripe_Payments_User, Stripe_Webhook_Guest
```

## Setup and deploy

Prerequisites: [Salesforce CLI](https://developer.salesforce.com/tools/salesforcecli) (`sf`), Node 20+, a Dev Hub or [Developer Edition org](https://developer.salesforce.com/signup), and a Stripe account in **test mode**.

```bash
git clone https://github.com/waleed43/sf-stripe-payments.git
cd sf-stripe-payments
npm install

sf org login web --set-default-dev-hub --alias devhub
sf org create scratch --definition-file config/project-scratch-def.json --alias stripe --set-default --duration-days 7
# or: sf org login web --alias stripe --set-default   (Developer Edition)

sf project deploy start
sf org assign permset --name Stripe_Payments_User
sf apex run test --test-level RunLocalTests --code-coverage --result-format human --wait 10
```

### 1. Add the Stripe API key (never in code)

In Setup, go to **Named Credentials → External Credentials → Stripe → Principals → Stripe_Principal**. Add an authentication parameter named `ApiKey` with your **test** secret key (`sk_test_...`), or a restricted key that can only write Checkout Sessions.

### 2. Expose the webhook through a Site

1. In Setup, go to **Sites**, register a Site domain if asked, then create a Site (for example `payments`) and activate it.
2. Open **Public Access Settings** and assign the **Stripe Webhook Guest** permission set to the Site guest user. It grants only the `StripeWebhookResource` class.
3. Your endpoint is `https://<your-site-domain>/services/apexrest/stripe/webhook`.

### 3. Create the Stripe webhook and store its secret

1. In the Stripe Dashboard (test mode), go to **Developers → Webhooks → Add endpoint** and use the URL above. Select the events `checkout.session.completed`, `checkout.session.async_payment_succeeded`, `checkout.session.async_payment_failed` and `checkout.session.expired`.
2. Copy the **signing secret** (`whsec_...`).
3. In Salesforce Setup, go to **Custom Settings → Stripe Settings → Manage → New (default organisation level)** and paste it into **Webhook Signing Secret**. You can also set Success and Cancel URLs here. By default the customer returns to the record page.

### 4. Add the component

The deploy includes the **Invoices** tab and the `Invoice_Record_Page` FlexiPage, set as the default Invoice record page. To use it on Opportunities too, open an Opportunity, click **Edit Page**, drag **Stripe Payment** onto the page, then save and activate. Optional demo data: `sf apex run --file scripts/apex/demo-data.apex`.

To test, create a link and pay with Stripe's test card `4242 4242 4242 4242`. The status changes to **Paid** live.

> **Security note.** The webhook runs as the Site guest user in `without sharing` mode. Its only authentication is the Stripe signature, which is why verification, replay protection and idempotency are tested so thoroughly. In an unmanaged org, Protected custom setting values are still visible to admins with _View All Custom Settings_. For a production package, store the secret in protected custom metadata inside a managed namespace.

## Local checks (no org needed)

```bash
npm run lint              # ESLint for LWC
npm run test:unit         # Jest tests for the LWC
npm run prettier:verify   # Prettier (also parses every Apex class)
npm run validate:xml      # all metadata XML well-formed
```

A GitHub Actions workflow that runs these checks is included at `ci/github-actions-ci.yml`. To enable it, move the file to `.github/workflows/`.

## Skills demonstrated

- REST integration with a payment provider: form-encoded requests, idempotency keys, error mapping and currency minor units
- Named Credential plus External Credential (Custom auth header) and permission-set principal access
- Inbound integrations: `@RestResource` on a Salesforce Site and the guest-user security model
- Webhook security: HMAC-SHA256 (`Crypto.generateMac`), constant-time compare, timestamp tolerance, idempotent processing and `FOR UPDATE` locking
- Event-driven architecture: Platform Events (`EventBus.publish`, publish-after-commit) and the LWC `empApi`
- Apex testing: `HttpCalloutMock`, `RestContext` simulation, `System.runAs` with a permission-set user, and `USER_MODE` enforcement
- LWC: `@wire` plus imperative Apex, `refreshApex`, clipboard API, toasts and Jest mocks for empApi

## Tested in a Developer Edition org

Deployed with `sf project deploy start` to a free Salesforce Developer Edition org on 2 Dec 2026. The Apex tests were run there with `sf apex run test --code-coverage`:

| Tests | Result      | Coverage of this project's classes and triggers |
| ----- | ----------- | ----------------------------------------------- |
| 22    | all passing | **99.3%** (270/272 lines)                       |

![Apex test results](docs/screenshots/apex-test-results.png)

## Screenshots

These are from the demo org. **No Stripe key is set in the demo org, and no real payment was made.** The "Paid" invoice was set to Paid by hand to show that state of the component. The callout and the webhook are covered by the mocked Apex tests above. A live run needs a Stripe test-mode key and a Site (see Setup).

**Paid invoice**

![Stripe Payment component on a paid invoice](docs/screenshots/invoice-paid.png)

**Draft invoice, ready to create a checkout link**

![Stripe Payment component on a draft invoice](docs/screenshots/invoice-draft.png)

## Licence

[MIT](LICENSE)
