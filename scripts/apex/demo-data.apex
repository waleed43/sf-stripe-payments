// Clearly fake demo data. Every record name starts with "Demo".
// Run with: sf apex run --file scripts/apex/demo-data.apex
List<Account> accs = new List<Account>{
    new Account(
        Name = 'Demo - Northwind Traders',
        Industry = 'Retail',
        Rating = 'Warm',
        Website = 'https://www.northwind.example/'
    ),
    new Account(Name = 'Demo - Contoso Health', Industry = 'Healthcare', Rating = 'Warm', Website = 'contoso.example'),
    new Account(
        Name = 'Demo - Fabrikam Logistics',
        Industry = 'Transportation',
        Rating = 'Cold',
        Website = 'HTTP://Fabrikam.example'
    ),
    new Account(Name = 'Demo - Tailspin Software', Industry = 'Technology', Rating = 'Warm')
};
insert accs;

// Invoices (Stripe). No Stripe key is configured; these records are demo states only.
insert new List<Invoice__c>{
    new Invoice__c(
        Account__c = accs[0].Id,
        Amount__c = 1250,
        Currency_Code__c = 'usd',
        Status__c = 'Draft',
        Description__c = 'Demo invoice - onboarding package'
    ),
    new Invoice__c(
        Account__c = accs[1].Id,
        Amount__c = 480,
        Currency_Code__c = 'usd',
        Status__c = 'Paid',
        Paid_At__c = System.now().addDays(-2),
        Description__c = 'Demo invoice - marked Paid by hand for the demo (no real Stripe payment)'
    )
};
