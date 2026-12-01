/**
 * Minimal Stripe REST client. Authentication is added by the Stripe External Credential
 * (Authorization: Bearer <secret key>), so this class never sees the key.
 */
public with sharing class StripeClient {
    public class StripeException extends Exception {
    }

    public class CheckoutSession {
        public String id;
        public String url;
    }

    /** Stripe amounts are in the smallest unit, except for zero-decimal currencies. */
    @TestVisible
    private static final Set<String> ZERO_DECIMAL = new Set<String>{
        'bif',
        'clp',
        'djf',
        'gnf',
        'jpy',
        'kmf',
        'krw',
        'mga',
        'pyg',
        'rwf',
        'ugx',
        'vnd',
        'vuv',
        'xaf',
        'xof',
        'xpf'
    };

    public static Long toMinorUnits(Decimal amount, String currencyCode) {
        Decimal factor = ZERO_DECIMAL.contains(currencyCode.toLowerCase()) ? 1 : 100;
        return (amount * factor).setScale(0, System.RoundingMode.HALF_UP).longValue();
    }

    public static Decimal fromMinorUnits(Long amount, String currencyCode) {
        if (amount == null) {
            return null;
        }
        Decimal factor = ZERO_DECIMAL.contains(currencyCode == null ? '' : currencyCode.toLowerCase()) ? 1 : 100;
        return Decimal.valueOf(amount) / factor;
    }

    public class CheckoutRequest {
        public Decimal amount;
        public String currencyCode;
        public String productName;
        public String successUrl;
        public String cancelUrl;
        public String clientReferenceId;
        public String customerEmail;
        public Map<String, String> metadata = new Map<String, String>();
        public String idempotencyKey;
    }

    public CheckoutSession createCheckoutSession(CheckoutRequest r) {
        List<String> params = new List<String>();
        add(params, 'mode', 'payment');
        add(params, 'line_items[0][quantity]', '1');
        add(params, 'line_items[0][price_data][currency]', r.currencyCode.toLowerCase());
        add(params, 'line_items[0][price_data][unit_amount]', String.valueOf(toMinorUnits(r.amount, r.currencyCode)));
        add(params, 'line_items[0][price_data][product_data][name]', r.productName);
        add(params, 'success_url', r.successUrl);
        add(params, 'cancel_url', r.cancelUrl);
        add(params, 'client_reference_id', r.clientReferenceId);
        add(params, 'customer_email', r.customerEmail);
        List<String> keys = new List<String>(r.metadata.keySet());
        keys.sort();
        for (String k : keys) {
            add(params, 'metadata[' + k + ']', r.metadata.get(k));
        }

        HttpRequest req = new HttpRequest();
        req.setEndpoint('callout:Stripe_API/v1/checkout/sessions');
        req.setMethod('POST');
        req.setTimeout(20000);
        req.setHeader('Content-Type', 'application/x-www-form-urlencoded');
        if (String.isNotBlank(r.idempotencyKey)) {
            req.setHeader('Idempotency-Key', r.idempotencyKey);
        }
        req.setBody(String.join(params, '&'));

        HttpResponse res = new Http().send(req);
        Map<String, Object> body = parse(res.getBody());
        if (res.getStatusCode() != 200) {
            throw new StripeException('Stripe error ' + res.getStatusCode() + ': ' + errorMessage(body));
        }
        CheckoutSession s = new CheckoutSession();
        s.id = (String) body.get('id');
        s.url = (String) body.get('url');
        if (String.isBlank(s.id) || String.isBlank(s.url)) {
            throw new StripeException('Stripe response did not include a session id and url');
        }
        return s;
    }

    private static void add(List<String> params, String key, String value) {
        if (String.isNotBlank(value)) {
            params.add(EncodingUtil.urlEncode(key, 'UTF-8') + '=' + EncodingUtil.urlEncode(value, 'UTF-8'));
        }
    }

    private static Map<String, Object> parse(String body) {
        try {
            return (Map<String, Object>) JSON.deserializeUntyped(body);
        } catch (Exception e) {
            throw new StripeException('Unexpected response from Stripe');
        }
    }

    private static String errorMessage(Map<String, Object> body) {
        Object err = body.get('error');
        if (err instanceof Map<String, Object>) {
            return String.valueOf(((Map<String, Object>) err).get('message'));
        }
        return 'unknown error';
    }
}
