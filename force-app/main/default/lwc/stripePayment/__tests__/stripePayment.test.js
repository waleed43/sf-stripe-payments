import { createElement } from 'lwc';
import StripePayment from 'c/stripePayment';
import getPaymentState from '@salesforce/apex/StripeCheckoutController.getPaymentState';
import createCheckout from '@salesforce/apex/StripeCheckoutController.createCheckout';
import { subscribe, unsubscribe } from 'lightning/empApi';

jest.mock(
    '@salesforce/apex/StripeCheckoutController.getPaymentState',
    () => {
        const { createApexTestWireAdapter } = require('@salesforce/sfdx-lwc-jest');
        return { default: createApexTestWireAdapter(jest.fn()) };
    },
    { virtual: true }
);
jest.mock('@salesforce/apex/StripeCheckoutController.createCheckout', () => ({ default: jest.fn() }), {
    virtual: true
});
jest.mock(
    'lightning/empApi',
    () => ({
        subscribe: jest.fn(),
        unsubscribe: jest.fn(),
        onError: jest.fn()
    }),
    { virtual: true }
);

const TOAST = 'lightning__showtoast';
const OPP_ID = '006000000000001AAA';
const LINK_SENT = {
    invoiceId: 'a00000000000001AAA',
    invoiceName: 'INV-00001',
    status: 'Link Sent',
    checkoutUrl: 'https://checkout.stripe.com/c/pay/cs_test_1',
    amount: 49,
    currencyCode: 'usd'
};

const flush = () => new Promise((resolve) => setTimeout(resolve, 0));
const $ = (el, id) => el.shadowRoot.querySelector(`[data-id="${id}"]`);

describe('c-stripe-payment', () => {
    let eventCallback;

    beforeEach(() => {
        subscribe.mockImplementation((channel, replayId, cb) => {
            eventCallback = cb;
            return Promise.resolve({ channel });
        });
    });

    afterEach(() => {
        while (document.body.firstChild) {
            document.body.removeChild(document.body.firstChild);
        }
        jest.clearAllMocks();
    });

    function mount() {
        const el = createElement('c-stripe-payment', { is: StripePayment });
        el.recordId = OPP_ID;
        document.body.appendChild(el);
        return el;
    }

    it('shows an empty state when there is no invoice yet', async () => {
        const el = mount();
        getPaymentState.emit(null);
        await flush();
        expect($(el, 'empty')).not.toBeNull();
        expect($(el, 'create').label).toBe('Create Stripe checkout link');
    });

    it('renders the invoice, status and link', async () => {
        const el = mount();
        getPaymentState.emit(LINK_SENT);
        await flush();
        expect($(el, 'invoice').textContent).toBe('INV-00001');
        expect($(el, 'status').textContent).toBe('Link Sent');
        expect($(el, 'link').href).toBe(LINK_SENT.checkoutUrl);
    });

    it('creates a checkout link and shows a success toast', async () => {
        createCheckout.mockResolvedValue(LINK_SENT);
        const el = mount();
        const toast = jest.fn();
        el.addEventListener(TOAST, toast);
        getPaymentState.emit(null);
        await flush();

        $(el, 'create').click();
        await flush();

        expect(createCheckout).toHaveBeenCalledWith({ recordId: OPP_ID });
        expect(toast.mock.calls[0][0].detail.variant).toBe('success');
        expect($(el, 'link')).not.toBeNull();
    });

    it('shows an error toast when Stripe fails', async () => {
        createCheckout.mockRejectedValue({
            body: { message: 'Stripe error 400: Invalid currency' }
        });
        const el = mount();
        const toast = jest.fn();
        el.addEventListener(TOAST, toast);
        getPaymentState.emit(null);
        await flush();

        $(el, 'create').click();
        await flush();

        expect(toast.mock.calls[0][0].detail).toMatchObject({
            variant: 'error',
            message: 'Stripe error 400: Invalid currency'
        });
    });

    it('subscribes to Payment_Status__e and reacts to its own events only', async () => {
        const el = mount();
        const toast = jest.fn();
        el.addEventListener(TOAST, toast);
        getPaymentState.emit(LINK_SENT);
        await flush();

        expect(subscribe).toHaveBeenCalledWith('/event/Payment_Status__e', -1, expect.any(Function));

        eventCallback({
            data: { payload: { Invoice_Id__c: 'someone-else', Status__c: 'Paid' } }
        });
        expect(toast).not.toHaveBeenCalled();

        eventCallback({
            data: {
                payload: { Invoice_Id__c: LINK_SENT.invoiceId, Status__c: 'Paid' }
            }
        });
        expect(toast.mock.calls[0][0].detail.title).toBe('Payment received');
    });

    it('disables the button and hides the link once paid', async () => {
        const el = mount();
        getPaymentState.emit({
            ...LINK_SENT,
            status: 'Paid',
            paidAt: '2026-01-01T10:00:00.000Z'
        });
        await flush();
        expect($(el, 'create').disabled).toBe(true);
        expect($(el, 'link')).toBeNull();
        expect($(el, 'status').className).toContain('slds-theme_success');
    });

    it('copies the link to the clipboard', async () => {
        const writeText = jest.fn(() => Promise.resolve());
        Object.assign(navigator, { clipboard: { writeText } });
        const el = mount();
        getPaymentState.emit(LINK_SENT);
        await flush();
        $(el, 'copy').click();
        await flush();
        expect(writeText).toHaveBeenCalledWith(LINK_SENT.checkoutUrl);
    });

    it('unsubscribes when removed and shows wire errors', async () => {
        const el = mount();
        await flush();
        getPaymentState.error({ message: 'No access' });
        await flush();
        expect($(el, 'error').textContent).toBe('No access');
        document.body.removeChild(el);
        expect(unsubscribe).toHaveBeenCalled();
    });
});
