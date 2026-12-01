/**
 * Backs the stripePayment LWC on Opportunity and Invoice__c record pages.
 */
public with sharing class StripeCheckoutController {
    public class PaymentState {
        @AuraEnabled
        public Id invoiceId;
        @AuraEnabled
        public String invoiceName;
        @AuraEnabled
        public String status;
        @AuraEnabled
        public String checkoutUrl;
        @AuraEnabled
        public Decimal amount;
        @AuraEnabled
        public String currencyCode;
        @AuraEnabled
        public Datetime paidAt;
    }

    /** Latest invoice for the record (the invoice itself, or the newest one on an Opportunity). */
    @AuraEnabled(cacheable=true)
    public static PaymentState getPaymentState(Id recordId) {
        List<Invoice__c> rows = [
            SELECT Id, Name, Status__c, Checkout_URL__c, Amount__c, Currency_Code__c, Paid_At__c
            FROM Invoice__c
            WHERE Id = :recordId OR Opportunity__c = :recordId
            WITH USER_MODE
            ORDER BY CreatedDate DESC
            LIMIT 1
        ];
        return rows.isEmpty() ? null : toState(rows[0]);
    }

    @AuraEnabled
    public static PaymentState createCheckout(Id recordId) {
        try {
            return toState(StripeCheckoutService.createCheckout(recordId));
        } catch (Exception e) {
            AuraHandledException ex = new AuraHandledException(e.getMessage());
            ex.setMessage(e.getMessage());
            throw ex;
        }
    }

    private static PaymentState toState(Invoice__c inv) {
        PaymentState s = new PaymentState();
        s.invoiceId = inv.Id;
        s.invoiceName = inv.Name;
        s.status = inv.Status__c;
        s.checkoutUrl = inv.Checkout_URL__c;
        s.amount = inv.Amount__c;
        s.currencyCode = inv.Currency_Code__c;
        s.paidAt = inv.Paid_At__c;
        return s;
    }
}
