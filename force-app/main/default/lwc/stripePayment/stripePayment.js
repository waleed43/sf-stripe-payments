import { LightningElement, api, wire } from 'lwc';
import { refreshApex } from '@salesforce/apex';
import { ShowToastEvent } from 'lightning/platformShowToastEvent';
import { subscribe, unsubscribe, onError } from 'lightning/empApi';
import getPaymentState from '@salesforce/apex/StripeCheckoutController.getPaymentState';
import createCheckout from '@salesforce/apex/StripeCheckoutController.createCheckout';

export const CHANNEL = '/event/Payment_Status__e';

const STATUS_THEME = {
    Draft: 'slds-badge',
    'Link Sent': 'slds-badge slds-badge_inverse',
    Processing: 'slds-badge slds-theme_warning',
    Paid: 'slds-badge slds-theme_success',
    Failed: 'slds-badge slds-theme_error',
    Expired: 'slds-badge slds-theme_error'
};

/**
 * Record page component for Opportunity and Invoice__c:
 * creates a Stripe Checkout link and updates live when the webhook publishes Payment_Status__e.
 */
export default class StripePayment extends LightningElement {
    @api recordId;

    state;
    error;
    isWorking = false;
    wiredResult;
    subscription;

    @wire(getPaymentState, { recordId: '$recordId' })
    wiredState(result) {
        this.wiredResult = result;
        if (result.data !== undefined) {
            this.state = result.data;
            this.error = undefined;
        } else if (result.error) {
            this.error = reduceError(result.error);
        }
    }

    connectedCallback() {
        onError((e) => {
            // Streaming errors should not break the component; the refresh button still works
            console.error('empApi error', JSON.stringify(e));
        });
        subscribe(CHANNEL, -1, (message) => this.handlePaymentEvent(message)).then((sub) => {
            this.subscription = sub;
        });
    }

    disconnectedCallback() {
        if (this.subscription) {
            unsubscribe(this.subscription, () => {});
            this.subscription = undefined;
        }
    }

    get hasState() {
        return !!this.state;
    }
    get statusClass() {
        return STATUS_THEME[this.state?.status] || 'slds-badge';
    }
    get isPaid() {
        return this.state?.status === 'Paid';
    }
    get hasLink() {
        return !!this.state?.checkoutUrl && !this.isPaid;
    }
    get buttonLabel() {
        return this.state ? 'Create new checkout link' : 'Create Stripe checkout link';
    }
    get buttonDisabled() {
        return this.isWorking || this.isPaid;
    }

    async handleCreate() {
        this.isWorking = true;
        try {
            this.state = await createCheckout({ recordId: this.recordId });
            this.toast('Checkout link created', 'Send the link to your customer.', 'success');
            await refreshApex(this.wiredResult);
        } catch (e) {
            this.toast('Could not create checkout link', reduceError(e), 'error');
        } finally {
            this.isWorking = false;
        }
    }

    async handleCopy() {
        try {
            await navigator.clipboard.writeText(this.state.checkoutUrl);
            this.toast('Copied', 'Checkout link copied to clipboard.', 'success');
        } catch {
            this.toast('Copy failed', 'Select the link and copy it manually.', 'warning');
        }
    }

    handleRefresh() {
        return refreshApex(this.wiredResult);
    }

    handlePaymentEvent(message) {
        const payload = message?.data?.payload || {};
        const mine =
            payload.Invoice_Id__c === this.state?.invoiceId ||
            payload.Invoice_Id__c === this.recordId ||
            payload.Record_Id__c === this.recordId;
        if (!mine) {
            return;
        }
        if (payload.Status__c === 'Paid') {
            this.toast('Payment received', 'Stripe confirmed the payment.', 'success');
        }
        refreshApex(this.wiredResult);
    }

    toast(title, message, variant) {
        this.dispatchEvent(new ShowToastEvent({ title, message, variant }));
    }
}

function reduceError(error) {
    if (Array.isArray(error?.body)) {
        return error.body.map((e) => e.message).join(', ');
    }
    return error?.body?.message || error?.message || 'Unknown error';
}
