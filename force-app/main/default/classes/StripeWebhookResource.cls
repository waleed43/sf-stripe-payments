/**
 * Public webhook endpoint for Stripe, exposed through a Salesforce Site:
 *   https://<your-site-domain>/services/apexrest/stripe/webhook
 *
 * Runs as the Site guest user, so it is "without sharing": every request is
 * authenticated by the Stripe-Signature HMAC instead of a Salesforce session.
 */
@RestResource(urlMapping='/stripe/webhook')
global without sharing class StripeWebhookResource {
    @HttpPost
    global static void handle() {
        RestRequest req = RestContext.request;
        RestResponse res = RestContext.response;
        StripeWebhookService.Result result = StripeWebhookService.process(
            req.headers.get('Stripe-Signature'),
            req.requestBody == null ? '' : req.requestBody.toString()
        );
        res.statusCode = result.statusCode;
        res.addHeader('Content-Type', 'application/json');
        res.responseBody = Blob.valueOf(JSON.serialize(new Map<String, Object>{ 'message' => result.message }));
    }
}
