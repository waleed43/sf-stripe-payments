/**
 * Verifies Stripe webhook signatures and applies checkout events to Invoice__c.
 * https://docs.stripe.com/webhooks#verify-manually
 */
public without sharing class StripeWebhookService {
    public static final Integer TOLERANCE_SECONDS = 300;

    public class Result {
        public Integer statusCode;
        public String message;
        public Result(Integer statusCode, String message) {
            this.statusCode = statusCode;
            this.message = message;
        }
    }

    @TestVisible
    private static Long nowOverride;

    @TestVisible
    private static Long nowSeconds() {
        return nowOverride != null ? nowOverride : Datetime.now().getTime() / 1000;
    }

    public static Result process(String signatureHeader, String payload) {
        String secret = StripeSettings.webhookSecret();
        if (String.isBlank(secret)) {
            // 500 so Stripe retries once the secret is configured
            return new Result(500, 'Webhook signing secret is not configured');
        }
        if (!isValidSignature(signatureHeader, payload, secret, nowSeconds())) {
            return new Result(400, 'Invalid signature');
        }
        Map<String, Object> event;
        try {
            event = (Map<String, Object>) JSON.deserializeUntyped(payload);
        } catch (Exception e) {
            return new Result(400, 'Invalid payload');
        }
        try {
            return handleEvent(event);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'Stripe webhook failed: ' + e.getMessage());
            return new Result(500, 'Processing failed');
        }
    }

    /**
     * Header format: t=1492774577,v1=5257a869...,v1=<second signature when secrets roll>
     * expected = hex(HMAC_SHA256(secret, t + "." + payload))
     */
    public static Boolean isValidSignature(String header, String payload, String secret, Long now) {
        if (String.isBlank(header)) {
            return false;
        }
        String timestamp;
        List<String> signatures = new List<String>();
        for (String part : header.split(',')) {
            Integer eq = part.indexOf('=');
            if (eq < 1) {
                continue;
            }
            String key = part.substring(0, eq).trim();
            String value = part.substring(eq + 1).trim();
            if (key == 't') {
                timestamp = value;
            } else if (key == 'v1') {
                signatures.add(value);
            }
        }
        if (timestamp == null || !timestamp.isNumeric() || signatures.isEmpty()) {
            return false;
        }
        if (Math.abs(now - Long.valueOf(timestamp)) > TOLERANCE_SECONDS) {
            return false; // replay protection
        }
        String expected = EncodingUtil.convertToHex(
            Crypto.generateMac('hmacSHA256', Blob.valueOf(timestamp + '.' + payload), Blob.valueOf(secret))
        );
        for (String sig : signatures) {
            if (constantTimeEquals(expected, sig)) {
                return true;
            }
        }
        return false;
    }

    @TestVisible
    private static Boolean constantTimeEquals(String a, String b) {
        if (a == null || b == null || a.length() != b.length()) {
            return false;
        }
        Integer diff = 0;
        for (Integer i = 0; i < a.length(); i++) {
            diff = diff | (a.charAt(i) ^ b.charAt(i));
        }
        return diff == 0;
    }

    private static Result handleEvent(Map<String, Object> event) {
        String eventId = (String) event.get('id');
        String type = (String) event.get('type');
        Map<String, Object> obj = (Map<String, Object>) ((Map<String, Object>) event.get('data')).get('object');

        String newStatus = statusFor(type, (String) obj.get('payment_status'));
        if (newStatus == null) {
            return new Result(200, 'Ignored event type ' + type);
        }

        String sessionId = (String) obj.get('id');
        List<Invoice__c> invoices = [
            SELECT Id, Opportunity__c, Status__c, Currency_Code__c, Last_Stripe_Event_Id__c
            FROM Invoice__c
            WHERE Stripe_Checkout_Session_Id__c = :sessionId
            LIMIT 1
            FOR UPDATE
        ];
        if (invoices.isEmpty()) {
            // 200 so Stripe does not keep retrying events for sessions created elsewhere
            return new Result(200, 'No invoice for session');
        }
        Invoice__c inv = invoices[0];
        if (eventId != null && eventId == inv.Last_Stripe_Event_Id__c) {
            return new Result(200, 'Duplicate event');
        }
        if (inv.Status__c == 'Paid' && newStatus != 'Paid') {
            return new Result(200, 'Invoice already paid');
        }

        inv.Status__c = newStatus;
        inv.Last_Stripe_Event_Id__c = eventId;
        if (obj.get('payment_intent') instanceof String) {
            inv.Stripe_Payment_Intent_Id__c = (String) obj.get('payment_intent');
        }
        if (newStatus == 'Paid') {
            inv.Paid_At__c = System.now();
        }
        update inv;

        Object total = obj.get('amount_total');
        PaymentEventPublisher.publish(
            new Payment_Status__e(
                Invoice_Id__c = inv.Id,
                Record_Id__c = inv.Opportunity__c,
                Status__c = newStatus,
                Stripe_Session_Id__c = sessionId,
                Amount__c = total == null
                    ? null
                    : StripeClient.fromMinorUnits(Long.valueOf(String.valueOf(total)), inv.Currency_Code__c)
            )
        );
        return new Result(200, 'Invoice ' + inv.Id + ' set to ' + newStatus);
    }

    @TestVisible
    private static String statusFor(String type, String paymentStatus) {
        switch on type {
            when 'checkout.session.completed' {
                // card payments are "paid" here; delayed methods (bank debits) arrive as "unpaid"
                return paymentStatus == 'paid' || paymentStatus == 'no_payment_required' ? 'Paid' : 'Processing';
            }
            when 'checkout.session.async_payment_succeeded' {
                return 'Paid';
            }
            when 'checkout.session.async_payment_failed' {
                return 'Failed';
            }
            when 'checkout.session.expired' {
                return 'Expired';
            }
            when else {
                return null;
            }
        }
    }
}
