// Developed by Aadhar Agarwal
// Unit tests for the OrderItemConfiguration trigger.

@IsTest
private class OrderItemConfigurationTest {
  private static Order testOrder(Id accountId) {
    Order record = new Order(AccountId = accountId, EffectiveDate = Date.today(), Status = 'Draft', Pricebook2Id = Test.getStandardPricebookId());
    insert record;
    return record;
  }

  // Quote.AccountId is populated by the platform from its Opportunity and is not reflected on the in-memory sObject.
  private static Order testOrderForQuote(Id quoteId) {
    Id accountId = [SELECT AccountId FROM Quote WHERE Id = :quoteId].AccountId;
    Order record = new Order(AccountId = accountId, QuoteId = quoteId, EffectiveDate = Date.today(), Status = 'Draft', Pricebook2Id = Test.getStandardPricebookId());
    insert record;
    return record;
  }

  @IsTest
  static void insertingAnOrderItemCopiesConfigurationFromItsQuoteLine() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);
    ConfigurationSnapshotService.saveConfiguration(root.Id, ShowroomTestData.pngDataUrl());
    Order order = testOrderForQuote(quote.Id);
    PricebookEntry entry = [SELECT Id FROM PricebookEntry WHERE Product2Id = :root.Product2Id LIMIT 1];

    Test.startTest();
    OrderItem item = new OrderItem(OrderId = order.Id, Product2Id = root.Product2Id, PricebookEntryId = entry.Id, Quantity = 1, UnitPrice = 1000, QuoteLineItemId = root.Id);
    insert item;
    Test.stopTest();

    OrderItem saved = [
      SELECT Configured_SKU__c, Configuration_Payload__c, Configuration_Snapshot_Id__c
      FROM OrderItem
      WHERE Id = :item.Id
    ];
    Assert.areEqual('TEST-BUNDLE', saved.Configured_SKU__c);
    Assert.isNotNull(saved.Configuration_Payload__c);
    Assert.isNotNull(saved.Configuration_Snapshot_Id__c);
  }

  @IsTest
  static void anOrderItemWithNoSourceLineIsUnaffected() {
    Account account = ShowroomTestData.account();
    Order order = testOrder(account.Id);
    Product2 product = ShowroomTestData.product('Plain Product', 'PLAIN-1');
    PricebookEntry entry = ShowroomTestData.priceFor(product.Id, 100);

    Test.startTest();
    OrderItem item = new OrderItem(OrderId = order.Id, Product2Id = product.Id, PricebookEntryId = entry.Id, Quantity = 1, UnitPrice = 100);
    insert item;
    Test.stopTest();

    OrderItem saved = [SELECT Configured_SKU__c FROM OrderItem WHERE Id = :item.Id];
    Assert.isNull(saved.Configured_SKU__c, 'No quote line was linked, so there is nothing to copy');
  }

  @IsTest
  static void anOrderItemLinkedToAnUnconfiguredLineStaysBlank() {
    Quote quote = ShowroomTestData.quote();
    // Deliberately never configured, so Configured_SKU__c is blank on the source line.
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);
    Order order = testOrderForQuote(quote.Id);
    PricebookEntry entry = [SELECT Id FROM PricebookEntry WHERE Product2Id = :root.Product2Id LIMIT 1];

    OrderItem item = new OrderItem(OrderId = order.Id, Product2Id = root.Product2Id, PricebookEntryId = entry.Id, Quantity = 1, UnitPrice = 1000, QuoteLineItemId = root.Id);
    insert item;

    OrderItem saved = [SELECT Configured_SKU__c FROM OrderItem WHERE Id = :item.Id];
    Assert.isNull(saved.Configured_SKU__c);
  }

  // The before-update half of the trigger.
  @IsTest
  static void updatingAnOrderItemBackfillsOnceItsSourceLineIsConfigured() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);
    Order order = testOrderForQuote(quote.Id);
    PricebookEntry entry = [SELECT Id FROM PricebookEntry WHERE Product2Id = :root.Product2Id LIMIT 1];
    OrderItem item = new OrderItem(OrderId = order.Id, Product2Id = root.Product2Id, PricebookEntryId = entry.Id, Quantity = 1, UnitPrice = 1000, QuoteLineItemId = root.Id);
    insert item;
    Assert.isNull([SELECT Configured_SKU__c FROM OrderItem WHERE Id = :item.Id].Configured_SKU__c, 'Nothing to copy yet - sanity check before the real assertion');

    ConfigurationSnapshotService.saveConfiguration(root.Id, ShowroomTestData.pngDataUrl());

    Test.startTest();
    item.Quantity = 2;
    update item;
    Test.stopTest();

    OrderItem saved = [SELECT Configured_SKU__c, Quantity FROM OrderItem WHERE Id = :item.Id];
    Assert.areEqual('TEST-BUNDLE', saved.Configured_SKU__c);
    Assert.areEqual(2, saved.Quantity);
  }

  @IsTest
  static void updatingAnOrderItemNeverOverwritesAnExistingSku() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);
    ConfigurationSnapshotService.saveConfiguration(root.Id, ShowroomTestData.pngDataUrl());
    Order order = testOrderForQuote(quote.Id);
    PricebookEntry entry = [SELECT Id FROM PricebookEntry WHERE Product2Id = :root.Product2Id LIMIT 1];
    OrderItem item = new OrderItem(
      OrderId = order.Id,
      Product2Id = root.Product2Id,
      PricebookEntryId = entry.Id,
      Quantity = 1,
      UnitPrice = 1000,
      QuoteLineItemId = root.Id,
      Configured_SKU__c = 'MANUAL-SKU'
    );
    insert item;

    Test.startTest();
    item.Quantity = 3;
    update item;
    Test.stopTest();

    Assert.areEqual('MANUAL-SKU', [SELECT Configured_SKU__c FROM OrderItem WHERE Id = :item.Id].Configured_SKU__c, 'A manually set SKU must survive an unrelated update');
  }
}
