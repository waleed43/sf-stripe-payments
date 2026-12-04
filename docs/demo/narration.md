# Narration: Stripe Payments demo video

English voiceover for [`demo.mp4`](demo.mp4). Generated with ElevenLabs text-to-speech (voice "JeongHun - Calm, Professional, Clear", model eleven_v4). The text below is the script. Times are approximate.

| Time | Narration                                                                                                                                   |
| ---- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| 0:00 | This project connects Salesforce invoices to Stripe Checkout. Here is an invoice that is already paid, showing its status and payment time. |
| 0:08 | A draft invoice offers a checkout link button. This demo org has no Stripe key, so no real link is created.                                 |
| 0:16 | Instead, I simulate the Stripe webhook result, so this payment is not real. The invoice is updated and a Platform Event is published.       |
| 0:27 | The component listens through the e m p API and updates live, with no page refresh. After a refresh, the record itself shows Status Paid.   |
| 0:37 | In the real flow, webhook signature checks, replay protection and idempotency are covered by mocked Apex tests. The source is on GitHub.    |

The video uses clearly fake "Demo" data and no real credentials.
