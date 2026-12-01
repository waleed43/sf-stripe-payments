/**
 * HttpCalloutMock for the Stripe API. Never makes a real callout.
 */
@IsTest
public class StripeCalloutMock implements HttpCalloutMock {
    public Integer statusCode = 200;
    public String body;
    public HttpRequest lastRequest;

    public static StripeCalloutMock session(String sessionId) {
        StripeCalloutMock m = new StripeCalloutMock();
        m.body = JSON.serialize(
            new Map<String, Object>{
                'id' => sessionId,
                'object' => 'checkout.session',
                'url' => 'https://checkout.stripe.com/c/pay/' + sessionId
            }
        );
        return m;
    }

    public static StripeCalloutMock error(Integer statusCode, String message) {
        StripeCalloutMock m = new StripeCalloutMock();
        m.statusCode = statusCode;
        m.body = JSON.serialize(new Map<String, Object>{ 'error' => new Map<String, Object>{ 'message' => message } });
        return m;
    }

    public HttpResponse respond(HttpRequest req) {
        lastRequest = req;
        HttpResponse res = new HttpResponse();
        res.setStatusCode(statusCode);
        res.setHeader('Content-Type', 'application/json');
        res.setBody(body);
        return res;
    }
}
