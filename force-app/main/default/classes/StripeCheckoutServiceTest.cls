@IsTest
private class StripeCheckoutServiceTest {
    private static Opportunity newOpportunity(Decimal amount) {
        Account acc = new Account(Name = 'Stripe Test Co');
        insert acc;
        Opportunity opp = new Opportunity(
            Name = 'Website build',
            AccountId = acc.Id,
            StageName = 'Prospecting',
            CloseDate = Date.today().addDays(30),
            Amount = amount
        );
        insert opp;
        return opp;
    }

    private static User rep() {
        return TestUserFactory.createUser('Stripe_Payments_User');
    }

    @IsTest
    static void createsInvoiceAndSessionFromOpportunity() {
        StripeCalloutMock mock = StripeCalloutMock.session('cs_test_123');
        Test.setMock(HttpCalloutMock.class, mock);

        System.runAs(rep()) {
            Opportunity opp = newOpportunity(125.50);
            Test.startTest();
            StripeCheckoutController.PaymentState state = StripeCheckoutController.createCheckout(opp.Id);
            Test.stopTest();

            Assert.areEqual('Link Sent', state.status);
            Assert.areEqual('https://checkout.stripe.com/c/pay/cs_test_123', state.checkoutUrl);

            Invoice__c inv = [
                SELECT Opportunity__c, Account__c, Amount__c, Stripe_Checkout_Session_Id__c, Status__c
                FROM Invoice__c
                WHERE Id = :state.invoiceId
            ];
            Assert.areEqual(opp.Id, inv.Opportunity__c);
            Assert.areEqual(opp.AccountId, inv.Account__c);
            Assert.areEqual(125.50, inv.Amount__c);
            Assert.areEqual('cs_test_123', inv.Stripe_Checkout_Session_Id__c);

            // The cacheable read used by the LWC returns the same invoice
            Assert.areEqual(state.invoiceId, StripeCheckoutController.getPaymentState(opp.Id).invoiceId);
        }

        HttpRequest req = mock.lastRequest;
        Assert.areEqual('callout:Stripe_API/v1/checkout/sessions', req.getEndpoint());
        Assert.areEqual('POST', req.getMethod());
        Assert.isNull(req.getHeader('Authorization'), 'The key is injected by the External Credential, not Apex');
        Assert.isNotNull(req.getHeader('Idempotency-Key'));
        String body = EncodingUtil.urlDecode(req.getBody(), 'UTF-8');
        Assert.isTrue(body.contains('line_items[0][price_data][unit_amount]=12550'), body);
        Assert.isTrue(body.contains('mode=payment'), body);
        Assert.isTrue(body.contains('metadata[salesforce_record_id]='), body);
    }

    @IsTest
    static void createsSessionForExistingInvoice() {
        StripeCalloutMock mock = StripeCalloutMock.session('cs_test_inv');
        Test.setMock(HttpCalloutMock.class, mock);

        System.runAs(rep()) {
            Invoice__c inv = new Invoice__c(Amount__c = 5000, Currency_Code__c = 'jpy', Description__c = 'Consulting');
            insert inv;

            Test.startTest();
            Invoice__c result = StripeCheckoutService.createCheckout(inv.Id);
            Test.stopTest();

            Assert.areEqual('Link Sent', result.Status__c);
            String body = EncodingUtil.urlDecode(mock.lastRequest.getBody(), 'UTF-8');
            Assert.isTrue(body.contains('[unit_amount]=5000'), 'JPY is a zero-decimal currency: ' + body);
            Assert.isTrue(body.contains('[currency]=jpy'), body);
            Assert.isTrue(body.contains('metadata[invoice_id]=' + inv.Id), body);
            Assert.isTrue(body.contains('[name]=Consulting'), body);
        }
    }

    @IsTest
    static void stripeErrorIsSurfaced() {
        Test.setMock(HttpCalloutMock.class, StripeCalloutMock.error(400, 'Invalid currency: xyz'));
        System.runAs(rep()) {
            Invoice__c inv = new Invoice__c(Amount__c = 10, Currency_Code__c = 'xyz');
            insert inv;

            Test.startTest();
            try {
                StripeCheckoutController.createCheckout(inv.Id);
                Assert.fail('Expected an error');
            } catch (AuraHandledException e) {
                Assert.isTrue(e.getMessage().contains('Invalid currency'), e.getMessage());
            }
            Test.stopTest();

            Assert.areEqual('Draft', [SELECT Status__c FROM Invoice__c WHERE Id = :inv.Id].Status__c);
        }
    }

    @IsTest
    static void malformedStripeResponse() {
        StripeCalloutMock mock = new StripeCalloutMock();
        mock.body = '<html>bad gateway</html>';
        Test.setMock(HttpCalloutMock.class, mock);
        System.runAs(rep()) {
            Invoice__c inv = new Invoice__c(Amount__c = 10);
            insert inv;

            Test.startTest();
            try {
                StripeCheckoutService.createCheckout(inv.Id);
                Assert.fail('Expected an error');
            } catch (StripeClient.StripeException e) {
                Assert.areEqual('Unexpected response from Stripe', e.getMessage());
            }
            Test.stopTest();
        }
    }

    @IsTest
    static void responseWithoutUrlIsRejected() {
        StripeCalloutMock mock = new StripeCalloutMock();
        mock.body = '{"id":"cs_test_x"}';
        Test.setMock(HttpCalloutMock.class, mock);
        System.runAs(rep()) {
            Invoice__c inv = new Invoice__c(Amount__c = 10);
            insert inv;

            Test.startTest();
            try {
                StripeCheckoutService.createCheckout(inv.Id);
                Assert.fail('Expected an error');
            } catch (StripeClient.StripeException e) {
                Assert.isTrue(e.getMessage().contains('session id and url'));
            }
            Test.stopTest();
        }
    }

    @IsTest
    static void validationHappensBeforeAnyCallout() {
        System.runAs(rep()) {
            Opportunity noAmount = newOpportunity(null);
            Invoice__c paid = new Invoice__c(Amount__c = 10, Status__c = 'Paid');
            insert paid;
            for (Id recordId : new List<Id>{ noAmount.Id, paid.Id, noAmount.AccountId, null }) {
                try {
                    StripeCheckoutService.createCheckout(recordId);
                    Assert.fail('Expected CheckoutException for ' + recordId);
                } catch (StripeCheckoutService.CheckoutException e) {
                    Assert.isNotNull(e.getMessage());
                }
            }
        }
    }

    @IsTest
    static void configuredUrlsAreUsed() {
        StripeSettings.settingsOverride = new Stripe_Settings__c(
            Success_URL__c = 'https://example.com/thanks',
            Cancel_URL__c = 'https://example.com/cancel'
        );
        StripeCalloutMock mock = StripeCalloutMock.session('cs_test_urls');
        Test.setMock(HttpCalloutMock.class, mock);
        System.runAs(rep()) {
            Invoice__c inv = new Invoice__c(Amount__c = 1);
            insert inv;

            Test.startTest();
            StripeCheckoutService.createCheckout(inv.Id);
            Test.stopTest();
        }
        String body = EncodingUtil.urlDecode(mock.lastRequest.getBody(), 'UTF-8');
        Assert.isTrue(body.contains('success_url=https://example.com/thanks'), body);
        Assert.isTrue(body.contains('cancel_url=https://example.com/cancel'), body);
    }

    @IsTest
    static void minorUnitConversion() {
        Assert.areEqual(1999L, StripeClient.toMinorUnits(19.99, 'USD'));
        Assert.areEqual(1000L, StripeClient.toMinorUnits(1000, 'jpy'));
        Assert.areEqual(19.99, StripeClient.fromMinorUnits(1999, 'usd'));
        Assert.areEqual(500, StripeClient.fromMinorUnits(500, 'JPY'));
        Assert.isNull(StripeClient.fromMinorUnits(null, 'usd'));
    }

    @IsTest
    static void noPaymentStateYet() {
        System.runAs(rep()) {
            Opportunity opp = newOpportunity(10);
            Assert.isNull(StripeCheckoutController.getPaymentState(opp.Id));
        }
    }
}
