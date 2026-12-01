/**
 * Creates a Stripe Checkout Session for an Opportunity or an Invoice__c.
 *
 * Callout first, DML second: Salesforce does not allow a callout after uncommitted DML,
 * so for an Opportunity the Invoice__c is inserted only after Stripe has answered.
 */
public with sharing class StripeCheckoutService {
    public class CheckoutException extends Exception {
    }

    @TestVisible
    private static StripeClient client = new StripeClient();

    public static Invoice__c createCheckout(Id recordId) {
        if (recordId == null) {
            throw new CheckoutException('A record Id is required.');
        }
        SObjectType t = recordId.getSObjectType();
        if (t == Opportunity.SObjectType) {
            return fromOpportunity(recordId);
        }
        if (t == Invoice__c.SObjectType) {
            return fromInvoice(recordId);
        }
        throw new CheckoutException('Checkout links can be created from an Opportunity or an Invoice.');
    }

    private static Invoice__c fromOpportunity(Id oppId) {
        Opportunity opp = [
            SELECT Id, Name, Amount, AccountId
            FROM Opportunity
            WHERE Id = :oppId
            WITH USER_MODE
        ];
        Invoice__c inv = new Invoice__c(
            Opportunity__c = opp.Id,
            Account__c = opp.AccountId,
            Amount__c = opp.Amount,
            Currency_Code__c = UserInfo.getDefaultCurrency().toLowerCase(),
            Description__c = opp.Name.abbreviate(255)
        );
        StripeClient.CheckoutSession s = callStripe(inv, opp.Id, 'opp-' + opp.Id + '-' + System.now().getTime());
        apply(inv, s);
        Database.insert(inv, AccessLevel.USER_MODE);
        return inv;
    }

    private static Invoice__c fromInvoice(Id invoiceId) {
        Invoice__c inv = [
            SELECT Id, Name, Amount__c, Currency_Code__c, Description__c, Status__c, Opportunity__c, Account__c
            FROM Invoice__c
            WHERE Id = :invoiceId
            WITH USER_MODE
        ];
        if (inv.Status__c == 'Paid') {
            throw new CheckoutException('This invoice is already paid.');
        }
        StripeClient.CheckoutSession s = callStripe(inv, inv.Id, 'inv-' + inv.Id + '-' + System.now().getTime());
        apply(inv, s);
        Database.update(inv, AccessLevel.USER_MODE);
        return inv;
    }

    private static StripeClient.CheckoutSession callStripe(Invoice__c inv, Id sourceId, String idempotencyKey) {
        if (inv.Amount__c == null || inv.Amount__c <= 0) {
            throw new CheckoutException('Amount must be greater than zero.');
        }
        StripeClient.CheckoutRequest r = new StripeClient.CheckoutRequest();
        r.amount = inv.Amount__c;
        r.currencyCode = String.isBlank(inv.Currency_Code__c) ? 'usd' : inv.Currency_Code__c;
        r.productName = String.isBlank(inv.Description__c) ? 'Invoice ' + inv.Name : inv.Description__c;
        r.successUrl = StripeSettings.successUrl(sourceId);
        r.cancelUrl = StripeSettings.cancelUrl(sourceId);
        r.clientReferenceId = sourceId;
        r.metadata.put('salesforce_record_id', sourceId);
        if (inv.Id != null) {
            r.metadata.put('invoice_id', inv.Id);
        }
        r.idempotencyKey = idempotencyKey;
        return client.createCheckoutSession(r);
    }

    private static void apply(Invoice__c inv, StripeClient.CheckoutSession s) {
        inv.Stripe_Checkout_Session_Id__c = s.id;
        inv.Checkout_URL__c = s.url;
        inv.Status__c = 'Link Sent';
    }
}
