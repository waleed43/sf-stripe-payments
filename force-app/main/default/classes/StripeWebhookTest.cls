@IsTest
private class StripeWebhookTest {
    private static final String SECRET = 'whsec_test_placeholder_not_a_real_secret';
    private static final Long NOW = 1767225600L; // fixed clock for signature tests

    @TestSetup
    static void setup() {
        Account acc = new Account(Name = 'Webhook Co');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'Deal',
            AccountId = acc.Id,
            StageName = 'Prospecting',
            CloseDate = Date.today(),
            Amount = 49
        );
        insert opp;
        insert new Invoice__c(
            Opportunity__c = opp.Id,
            Amount__c = 49,
            Currency_Code__c = 'usd',
            Status__c = 'Link Sent',
            Stripe_Checkout_Session_Id__c = 'cs_test_abc'
        );
    }

    private static String eventJson(String eventId, String type, String sessionId, String paymentStatus) {
        return JSON.serialize(
            new Map<String, Object>{
                'id' => eventId,
                'type' => type,
                'data' => new Map<String, Object>{
                    'object' => new Map<String, Object>{
                        'id' => sessionId,
                        'object' => 'checkout.session',
                        'payment_status' => paymentStatus,
                        'payment_intent' => 'pi_test_1',
                        'amount_total' => 4900
                    }
                }
            }
        );
    }

    private static String sign(String payload, Long timestamp, String secret) {
        String sig = EncodingUtil.convertToHex(
            Crypto.generateMac(
                'hmacSHA256',
                Blob.valueOf(String.valueOf(timestamp) + '.' + payload),
                Blob.valueOf(secret)
            )
        );
        return 't=' + timestamp + ',v1=' + sig;
    }

    private static RestResponse post(String payload, String signatureHeader) {
        RestRequest req = new RestRequest();
        req.requestURI = '/services/apexrest/stripe/webhook';
        req.httpMethod = 'POST';
        req.requestBody = Blob.valueOf(payload);
        if (signatureHeader != null) {
            req.headers.put('Stripe-Signature', signatureHeader);
        }
        RestContext.request = req;
        RestContext.response = new RestResponse();
        StripeWebhookResource.handle();
        return RestContext.response;
    }

    private static void configure() {
        StripeSettings.settingsOverride = new Stripe_Settings__c(Webhook_Signing_Secret__c = SECRET);
        StripeWebhookService.nowOverride = NOW;
    }

    private static Invoice__c invoice() {
        return [
            SELECT Status__c, Paid_At__c, Stripe_Payment_Intent_Id__c, Last_Stripe_Event_Id__c
            FROM Invoice__c
            WHERE Stripe_Checkout_Session_Id__c = 'cs_test_abc'
        ];
    }

    @IsTest
    static void completedSessionMarksInvoicePaidAndPublishesEvent() {
        configure();
        String payload = eventJson('evt_1', 'checkout.session.completed', 'cs_test_abc', 'paid');

        Test.startTest();
        RestResponse res = post(payload, sign(payload, NOW, SECRET));
        Test.stopTest();

        Assert.areEqual(200, res.statusCode);
        Invoice__c inv = invoice();
        Assert.areEqual('Paid', inv.Status__c);
        Assert.isNotNull(inv.Paid_At__c);
        Assert.areEqual('pi_test_1', inv.Stripe_Payment_Intent_Id__c);
        Assert.areEqual('evt_1', inv.Last_Stripe_Event_Id__c);

        Assert.areEqual(1, PaymentEventPublisher.published.size());
        Payment_Status__e evt = PaymentEventPublisher.published[0];
        Assert.areEqual('Paid', evt.Status__c);
        Assert.areEqual(49, evt.Amount__c);
        Assert.areEqual('cs_test_abc', evt.Stripe_Session_Id__c);
    }

    @IsTest
    static void delayedPaymentGoesProcessingThenPaid() {
        configure();
        String p1 = eventJson('evt_a', 'checkout.session.completed', 'cs_test_abc', 'unpaid');
        Assert.areEqual(200, post(p1, sign(p1, NOW, SECRET)).statusCode);
        Assert.areEqual('Processing', invoice().Status__c);

        String p2 = eventJson('evt_b', 'checkout.session.async_payment_succeeded', 'cs_test_abc', 'paid');
        Assert.areEqual(200, post(p2, sign(p2, NOW, SECRET)).statusCode);
        Assert.areEqual('Paid', invoice().Status__c);
    }

    @IsTest
    static void asyncFailureAndExpiry() {
        configure();
        String failed = eventJson('evt_f', 'checkout.session.async_payment_failed', 'cs_test_abc', 'unpaid');
        post(failed, sign(failed, NOW, SECRET));
        Assert.areEqual('Failed', invoice().Status__c);

        String expired = eventJson('evt_e', 'checkout.session.expired', 'cs_test_abc', 'unpaid');
        post(expired, sign(expired, NOW, SECRET));
        Assert.areEqual('Expired', invoice().Status__c);
    }

    @IsTest
    static void paidInvoiceIsNotDowngraded() {
        configure();
        String paid = eventJson('evt_p', 'checkout.session.completed', 'cs_test_abc', 'paid');
        post(paid, sign(paid, NOW, SECRET));
        String expired = eventJson('evt_x', 'checkout.session.expired', 'cs_test_abc', 'unpaid');
        RestResponse res = post(expired, sign(expired, NOW, SECRET));
        Assert.areEqual(200, res.statusCode);
        Assert.areEqual('Paid', invoice().Status__c);
    }

    @IsTest
    static void duplicateEventIsIgnored() {
        configure();
        String payload = eventJson('evt_dup', 'checkout.session.completed', 'cs_test_abc', 'paid');
        post(payload, sign(payload, NOW, SECRET));
        RestResponse res = post(payload, sign(payload, NOW, SECRET));
        Assert.areEqual(200, res.statusCode);
        Assert.isTrue(res.responseBody.toString().contains('Duplicate'));
        Assert.areEqual(1, PaymentEventPublisher.published.size(), 'Only one event published');
    }

    @IsTest
    static void invalidSignatureIsRejected() {
        configure();
        String payload = eventJson('evt_bad', 'checkout.session.completed', 'cs_test_abc', 'paid');
        Assert.areEqual(400, post(payload, sign(payload, NOW, 'whsec_wrong')).statusCode);
        Assert.areEqual(400, post(payload, null).statusCode, 'Missing header');
        Assert.areEqual(400, post(payload, 't=abc,v1=123').statusCode, 'Non-numeric timestamp');
        Assert.areEqual(400, post(payload, 'garbage').statusCode, 'No parts');
        Assert.areEqual(400, post(payload + ' ', sign(payload, NOW, SECRET)).statusCode, 'Tampered body');
        Assert.areEqual('Link Sent', invoice().Status__c);
    }

    @IsTest
    static void staleTimestampIsRejected() {
        configure();
        String payload = eventJson('evt_old', 'checkout.session.completed', 'cs_test_abc', 'paid');
        Long old = NOW - StripeWebhookService.TOLERANCE_SECONDS - 1;
        Assert.areEqual(400, post(payload, sign(payload, old, SECRET)).statusCode);
    }

    @IsTest
    static void acceptsAnyValidV1WhenSecretsRoll() {
        configure();
        String payload = eventJson('evt_roll', 'checkout.session.completed', 'cs_test_abc', 'paid');
        String header = sign(payload, NOW, SECRET).replace(',v1=', ',v1=deadbeef,v1=');
        Assert.areEqual(200, post(payload, header).statusCode);
    }

    @IsTest
    static void missingSecretReturns500() {
        StripeSettings.settingsOverride = new Stripe_Settings__c();
        String payload = eventJson('evt_1', 'checkout.session.completed', 'cs_test_abc', 'paid');
        Assert.areEqual(500, post(payload, sign(payload, NOW, SECRET)).statusCode);
    }

    @IsTest
    static void ignoredAndUnknownEvents() {
        configure();
        String other = eventJson('evt_o', 'customer.created', 'cus_1', null);
        RestResponse res = post(other, sign(other, NOW, SECRET));
        Assert.areEqual(200, res.statusCode);
        Assert.isTrue(res.responseBody.toString().contains('Ignored'));

        String unknown = eventJson('evt_u', 'checkout.session.completed', 'cs_test_unknown', 'paid');
        res = post(unknown, sign(unknown, NOW, SECRET));
        Assert.areEqual(200, res.statusCode);
        Assert.isTrue(res.responseBody.toString().contains('No invoice'));
    }

    @IsTest
    static void invalidPayloads() {
        configure();
        String notJson = 'not json';
        Assert.areEqual(400, post(notJson, sign(notJson, NOW, SECRET)).statusCode);
        String noData = '{"id":"evt_n","type":"checkout.session.completed"}';
        Assert.areEqual(500, post(noData, sign(noData, NOW, SECRET)).statusCode, 'Processing error so Stripe retries');
    }

    @IsTest
    static void helpers() {
        Assert.isTrue(StripeWebhookService.constantTimeEquals('abc', 'abc'));
        Assert.isFalse(StripeWebhookService.constantTimeEquals('abc', 'abd'));
        Assert.isFalse(StripeWebhookService.constantTimeEquals('abc', 'ab'));
        Assert.isFalse(StripeWebhookService.constantTimeEquals(null, 'ab'));
        Assert.isNotNull(StripeWebhookService.nowSeconds());
        Assert.areEqual('Paid', StripeWebhookService.statusFor('checkout.session.completed', 'no_payment_required'));
    }
}
