/**
 * Reads Stripe_Settings__c (org data entered in Setup; never in source control).
 * The Stripe secret API key is NOT here: it lives in the Stripe External Credential.
 */
public with sharing class StripeSettings {
    @TestVisible
    private static Stripe_Settings__c settingsOverride;

    private static Stripe_Settings__c settings() {
        if (settingsOverride != null) {
            return settingsOverride;
        }
        Stripe_Settings__c s = Stripe_Settings__c.getOrgDefaults();
        return s == null ? new Stripe_Settings__c() : s;
    }

    public static String webhookSecret() {
        return settings().Webhook_Signing_Secret__c;
    }

    public static String successUrl(Id recordId) {
        return withDefault(settings().Success_URL__c, recordId);
    }

    public static String cancelUrl(Id recordId) {
        return withDefault(settings().Cancel_URL__c, recordId);
    }

    private static String withDefault(String configured, Id recordId) {
        if (String.isNotBlank(configured)) {
            return configured;
        }
        return URL.getOrgDomainUrl().toExternalForm() + '/' + recordId;
    }
}
