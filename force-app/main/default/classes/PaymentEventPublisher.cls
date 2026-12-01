/**
 * Publishes Payment_Status__e so LWCs (empApi), Flows and other subscribers react in real time.
 */
public without sharing class PaymentEventPublisher {
    @TestVisible
    private static List<Payment_Status__e> published = new List<Payment_Status__e>();

    public static void publish(Payment_Status__e event) {
        Database.SaveResult sr = EventBus.publish(event);
        if (!sr.isSuccess()) {
            System.debug(LoggingLevel.ERROR, 'Payment_Status__e publish failed: ' + sr.getErrors());
        }
        published.add(event);
    }
}
