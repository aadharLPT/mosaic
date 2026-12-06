// Developed by Aadhar Agarwal
// Shared test data factory for the Virtual Showroom and configuration test classes.

@IsTest
public class ShowroomTestData {
  public static Account account() {
    Account record = new Account(Name = 'Test Account');
    insert record;
    return record;
  }

  public static Opportunity opportunity(Id accountId) {
    Opportunity record = new Opportunity(Name = 'Test Opportunity', StageName = 'Prospecting', CloseDate = Date.today().addDays(30), AccountId = accountId);
    insert record;
    return record;
  }

  // A quote with an account, so the showroom's accountName path is exercised.
  public static Quote quote() {
    Account acct = account();
    Opportunity opp = opportunity(acct.Id);
    Quote record = new Quote(Name = 'Test Quote', OpportunityId = opp.Id, Pricebook2Id = Test.getStandardPricebookId());
    insert record;
    return record;
  }

  public static Product2 product(String name, String code) {
    Product2 record = new Product2(Name = name, ProductCode = code, IsActive = true);
    insert record;
    return record;
  }

  public static PricebookEntry priceFor(Id productId, Decimal price) {
    PricebookEntry record = new PricebookEntry(Pricebook2Id = Test.getStandardPricebookId(), Product2Id = productId, UnitPrice = price, IsActive = true);
    insert record;
    return record;
  }

  // Three real, persisted quote lines, but flat.
  public static QuoteLineItem persistedLines(Id quoteId) {
    Product2 bundle = product('Test Bundle', 'TEST-BUNDLE');
    Product2 componentA = product('Test Component A', 'TEST-A');
    Product2 componentB = product('Test Component B', 'TEST-B');
    PricebookEntry bundlePrice = priceFor(bundle.Id, 1000);
    PricebookEntry priceA = priceFor(componentA.Id, 200);
    PricebookEntry priceB = priceFor(componentB.Id, 300);

    QuoteLineItem parent = new QuoteLineItem(QuoteId = quoteId, Product2Id = bundle.Id, PricebookEntryId = bundlePrice.Id, Quantity = 1, UnitPrice = 1000);
    insert parent;

    insert new List<QuoteLineItem>{ componentLine(quoteId, componentA.Id, priceA.Id, 1, 200, parent.Id), componentLine(quoteId, componentB.Id, priceB.Id, 2, 300, parent.Id) };
    return parent;
  }

  private static QuoteLineItem componentLine(Id quoteId, Id productId, Id priceId, Decimal quantity, Decimal unitPrice, Id parentId) {
    return new QuoteLineItem(QuoteId = quoteId, Product2Id = productId, PricebookEntryId = priceId, Quantity = quantity, UnitPrice = unitPrice);
  }

  // In-memory lines forming a bundle: one parent with two components beneath it.
  public static List<QuoteLineItem> inMemoryBundle() {
    Id parentId = fakeId(QuoteLineItem.SObjectType, 1);
    return new List<QuoteLineItem>{
      lineJson(parentId, fakeId(Product2.SObjectType, 1), 'Test Bundle', 1, 1000, 1000, null),
      lineJson(fakeId(QuoteLineItem.SObjectType, 2), fakeId(Product2.SObjectType, 2), 'Test Component A', 1, 200, 200, parentId),
      lineJson(fakeId(QuoteLineItem.SObjectType, 3), fakeId(Product2.SObjectType, 3), 'Test Component B', 2, 300, 600, parentId)
    };
  }

  private static QuoteLineItem lineJson(Id lineId, Id productId, String productName, Decimal quantity, Decimal unitPrice, Decimal totalPrice, Id parentId) {
    Map<String, Object> fields = new Map<String, Object>{
      'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineItem' },
      'Id' => lineId,
      'Product2Id' => productId,
      'Product2' => new Map<String, Object>{ 'attributes' => new Map<String, Object>{ 'type' => 'Product2' }, 'Id' => productId, 'Name' => productName },
      'Quantity' => quantity,
      'UnitPrice' => unitPrice,
      'TotalPrice' => totalPrice,
      'ParentQuoteLineItemId' => parentId
    };
    return (QuoteLineItem) JSON.deserialize(JSON.serialize(fields), QuoteLineItem.class);
  }

  // A syntactically valid Id for a record that does not exist, which is enough for in-memory wiring.
  public static Id fakeId(Schema.SObjectType type, Integer index) {
    return Id.valueOf(type.getDescribe().getKeyPrefix() + '0'.repeat(12 - String.valueOf(index).length()) + String.valueOf(index));
  }

  public static Showroom_Token__c token(Id quoteId) {
    return token(quoteId, false, null);
  }

  public static Showroom_Token__c token(Id quoteId, Boolean otpRequired, String recipient) {
    Showroom_Token__c record = new Showroom_Token__c(
      Token__c = 'test-' + String.valueOf(Math.abs(Crypto.getRandomInteger())),
      Quote__c = quoteId,
      Expiry__c = Datetime.now().addDays(30),
      OTP_Required__c = otpRequired,
      Recipient_Email__c = recipient,
      Status__c = 'Active'
    );
    insert record;
    return record;
  }

  // A 1x1 PNG, enough to prove an image round-trips without carrying a large literal.
  public static String pngDataUrl() {
    return 'data:image/png;base64,' + rawPng();
  }

  public static String rawPng() {
    return 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
  }
}
