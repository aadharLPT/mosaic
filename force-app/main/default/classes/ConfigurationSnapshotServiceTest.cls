// Developed by Aadhar Agarwal
// Unit tests for ConfigurationSnapshotService.

@IsTest
private class ConfigurationSnapshotServiceTest {
  private static Integer countOccurrences(String haystack, String needle) {
    Integer count = 0;
    Integer index = haystack.indexOf(needle);
    while (index >= 0) {
      count++;
      index = haystack.indexOf(needle, index + needle.length());
    }
    return count;
  }

  @IsTest
  static void saveConfigurationStampsSkuPayloadAndSnapshot() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);

    Test.startTest();
    ConfigurationSnapshotService.ConfigurationResult result = ConfigurationSnapshotService.saveConfiguration(root.Id, ShowroomTestData.pngDataUrl());
    Test.stopTest();

    // Root only, no children: the factory cannot make its components real children, so the components query finds none.
    Assert.isNotNull(result.contentDocumentId, 'A file should have been created');
    Assert.areEqual('TEST-BUNDLE', result.configuredSku);
    Assert.isTrue(result.payloadLength > 0);

    QuoteLineItem saved = [SELECT Configured_SKU__c, Configuration_Payload__c, Configuration_Snapshot_Id__c FROM QuoteLineItem WHERE Id = :root.Id];
    Assert.areEqual('TEST-BUNDLE', saved.Configured_SKU__c);
    Assert.isNotNull(saved.Configuration_Payload__c);
    Assert.areEqual(result.contentDocumentId, saved.Configuration_Snapshot_Id__c);
  }

  @IsTest
  static void saveConfigurationRequiresAQuoteLineId() {
    try {
      ConfigurationSnapshotService.saveConfiguration(null, ShowroomTestData.pngDataUrl());
      Assert.fail('A null quoteLineId must be refused');
    } catch (AuraHandledException e) {
      // Expected; the message is not asserted, since AuraHandledException hides it by design.
    }
  }

  @IsTest
  static void saveConfigurationRejectsAnUnknownLine() {
    Id fakeLineId = ShowroomTestData.fakeId(QuoteLineItem.SObjectType, 999);

    try {
      ConfigurationSnapshotService.saveConfiguration(fakeLineId, ShowroomTestData.pngDataUrl());
      Assert.fail('A quote line that does not exist must be refused');
    } catch (AuraHandledException e) {
      // Expected.
    }
  }

  // Omitting the PNG refreshes the SKU and payload but leaves the existing snapshot untouched.
  @IsTest
  static void savingWithNoImageKeepsTheExistingSnapshot() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);
    ConfigurationSnapshotService.ConfigurationResult first = ConfigurationSnapshotService.saveConfiguration(root.Id, ShowroomTestData.pngDataUrl());

    Test.startTest();
    ConfigurationSnapshotService.ConfigurationResult second = ConfigurationSnapshotService.saveConfiguration(root.Id, null);
    Test.stopTest();

    Assert.areEqual(first.contentDocumentId, second.contentDocumentId, 'No new image was supplied, so the existing document must be kept');
  }

  // Re-saving the same line supersedes the file rather than creating a second document.
  @IsTest
  static void resavingTheSameLineSupersedesRatherThanDuplicates() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);

    Test.startTest();
    ConfigurationSnapshotService.ConfigurationResult first = ConfigurationSnapshotService.saveConfiguration(root.Id, ShowroomTestData.pngDataUrl());
    ConfigurationSnapshotService.ConfigurationResult second = ConfigurationSnapshotService.saveConfiguration(root.Id, ShowroomTestData.pngDataUrl());
    Test.stopTest();

    Assert.areEqual(first.contentDocumentId, second.contentDocumentId, 'Same document, superseded');
    Id documentId = (Id) second.contentDocumentId;
    Integer versions = [SELECT COUNT() FROM ContentVersion WHERE ContentDocumentId = :documentId];
    Assert.areEqual(2, versions, 'Two saves should leave two versions on one document');
  }

  // Two configured bundles on one quote must both survive in Saved_Configuration__c.
  @IsTest
  static void savingTwoBundlesOnOneQuoteKeepsBothDrawings() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem rootA = ShowroomTestData.persistedLines(quote.Id);
    Product2 productB = ShowroomTestData.product('Second Bundle', 'SECOND-BUNDLE');
    PricebookEntry priceB = ShowroomTestData.priceFor(productB.Id, 500);
    QuoteLineItem rootB = new QuoteLineItem(QuoteId = quote.Id, Product2Id = productB.Id, PricebookEntryId = priceB.Id, Quantity = 1, UnitPrice = 500);
    insert rootB;

    Test.startTest();
    ConfigurationSnapshotService.saveConfiguration(rootA.Id, ShowroomTestData.pngDataUrl());
    ConfigurationSnapshotService.saveConfiguration(rootB.Id, ShowroomTestData.pngDataUrl());
    Test.stopTest();

    String drawings = [SELECT Saved_Configuration__c FROM Quote WHERE Id = :quote.Id].Saved_Configuration__c;
    Assert.isNotNull(drawings);
    Assert.areEqual(2, countOccurrences(drawings, '<img'), 'Both bundles should keep their own drawing');
  }

  @IsTest
  static void currentPayloadReflectsTheDatabaseRightNow() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);

    Test.startTest();
    String payload = ConfigurationSnapshotService.currentPayload(root.Id);
    Test.stopTest();

    Assert.isNotNull(payload);
    Assert.isTrue(payload.contains('TEST-BUNDLE'), 'Payload: ' + payload);
  }

  @IsTest
  static void currentPayloadIsNullForAnUnknownLine() {
    String payload = ConfigurationSnapshotService.currentPayload(ShowroomTestData.fakeId(QuoteLineItem.SObjectType, 42));
    Assert.isNull(payload);
  }

  @IsTest
  static void fingerprintIsNullWithNoQuoteIdOrNoLines() {
    Assert.isNull(ConfigurationSnapshotService.configurationFingerprint(null));

    Quote quote = ShowroomTestData.quote();
    Assert.isNull(ConfigurationSnapshotService.configurationFingerprint(quote.Id), 'A quote with no lines has nothing to fingerprint');
  }

  @IsTest
  static void fingerprintIsStableAcrossRepeatedReads() {
    Quote quote = ShowroomTestData.quote();
    ShowroomTestData.persistedLines(quote.Id);

    String first = ConfigurationSnapshotService.configurationFingerprint(quote.Id);
    String second = ConfigurationSnapshotService.configurationFingerprint(quote.Id);

    Assert.isNotNull(first);
    Assert.areEqual(first, second, 'Reading twice with nothing changed must produce the same hash');
  }

  @IsTest
  static void fingerprintChangesWhenALineChangesAndReturnsWhenReverted() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);
    String original = ConfigurationSnapshotService.configurationFingerprint(quote.Id);

    root.Quantity = 9;
    update root;
    String changed = ConfigurationSnapshotService.configurationFingerprint(quote.Id);
    Assert.areNotEqual(original, changed, 'A quantity change must move the fingerprint');

    root.Quantity = 1;
    update root;
    String reverted = ConfigurationSnapshotService.configurationFingerprint(quote.Id);
    Assert.areEqual(original, reverted, 'Reverting the change must reproduce the original fingerprint');
  }

  // Two reads a moment apart, with nothing changed, must not disagree just because time moved on between them.
  @IsTest
  static void fingerprintDoesNotDependOnWhenItIsRead() {
    Quote quote = ShowroomTestData.quote();
    ShowroomTestData.persistedLines(quote.Id);

    String first = ConfigurationSnapshotService.configurationFingerprint(quote.Id);
    // A no-op DML forces a fresh transaction moment without changing any hashed field.
    update new Quote(Id = quote.Id, Description = 'still unrelated to the fingerprint');
    String second = ConfigurationSnapshotService.configurationFingerprint(quote.Id);

    Assert.areEqual(first, second);
  }

  @IsTest
  static void saveSnapshotRequiresATargetRecord() {
    try {
      ConfigurationSnapshotService.saveSnapshot(null, ShowroomTestData.pngDataUrl(), 'x.png');
      Assert.fail('A null target record must be refused');
    } catch (AuraHandledException e) {
      // Expected.
    }
  }

  @IsTest
  static void saveSnapshotRequiresAnImage() {
    Quote quote = ShowroomTestData.quote();
    try {
      ConfigurationSnapshotService.saveSnapshot(quote.Id, '', 'x.png');
      Assert.fail('A blank image must be refused');
    } catch (AuraHandledException e) {
      // Expected.
    }
  }

  @IsTest
  static void saveSnapshotAcceptsARawBase64StringWithNoDataUrlPrefix() {
    Quote quote = ShowroomTestData.quote();

    Test.startTest();
    Id documentId = ConfigurationSnapshotService.saveSnapshot(quote.Id, ShowroomTestData.rawPng(), 'raw.png');
    Test.stopTest();

    Assert.isNotNull(documentId);
  }

  @IsTest
  static void copyingConfigurationSkipsALineWithNoConfiguredSku() {
    Quote quote = ShowroomTestData.quote();
    // Deliberately never saved a configuration, so Configured_SKU__c is blank on the source.
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);

    OrderItem item = new OrderItem(QuoteLineItemId = root.Id);
    List<OrderItem> items = new List<OrderItem>{ item };

    Test.startTest();
    ConfigurationSnapshotService.applyQuoteLineConfiguration(items);
    Test.stopTest();

    Assert.isNull(items[0].Configured_SKU__c, 'An unconfigured source has nothing to copy');
  }

  @IsTest
  static void copyingConfigurationSkipsAnItemWithNoSourceLine() {
    OrderItem item = new OrderItem();
    List<OrderItem> items = new List<OrderItem>{ item };

    ConfigurationSnapshotService.applyQuoteLineConfiguration(items);

    Assert.isNull(items[0].Configured_SKU__c);
  }

  @IsTest
  static void copyingConfigurationFillsABlankSkuFromTheSourceLine() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);
    ConfigurationSnapshotService.saveConfiguration(root.Id, ShowroomTestData.pngDataUrl());

    OrderItem item = new OrderItem(QuoteLineItemId = root.Id);
    List<OrderItem> items = new List<OrderItem>{ item };

    Test.startTest();
    ConfigurationSnapshotService.applyQuoteLineConfiguration(items);
    Test.stopTest();

    Assert.areEqual('TEST-BUNDLE', items[0].Configured_SKU__c);
    Assert.isNotNull(items[0].Configuration_Payload__c);
    Assert.isNotNull(items[0].Configuration_Snapshot_Id__c);
  }

  @IsTest
  static void copyingConfigurationNeverOverwritesAManuallySetSku() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);
    ConfigurationSnapshotService.saveConfiguration(root.Id, ShowroomTestData.pngDataUrl());

    OrderItem item = new OrderItem(QuoteLineItemId = root.Id, Configured_SKU__c = 'MANUAL-SKU');
    List<OrderItem> items = new List<OrderItem>{ item };

    ConfigurationSnapshotService.applyQuoteLineConfiguration(items);

    Assert.areEqual('MANUAL-SKU', items[0].Configured_SKU__c, 'A pre-set value must survive untouched');
  }
}
