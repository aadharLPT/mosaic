// Developed by Aadhar Agarwal
// Unit tests for QuoteDocumentController.

@IsTest
private class QuoteDocumentControllerTest {
  @IsTest
  static void testGetQuoteSummary_NullQuote_ReturnsEmptySummary() {
    QuoteDocumentController.QuoteSummary summary = QuoteDocumentController.getQuoteSummary(null);

    System.assertNotEquals(null, summary, 'A summary is always returned, never null');
    System.assertEquals(0, summary.lines.size());
    System.assertEquals(null, summary.grandTotal);
    System.assertEquals(false, summary.showDiscountColumn);
    System.assertEquals(false, summary.showTax);
    System.assertEquals(false, summary.showShipping);
  }

  @IsTest
  static void testGetQuoteSummary_UnknownQuote_ReturnsEmptySummary() {
    QuoteDocumentController.QuoteSummary summary = QuoteDocumentController.getQuoteSummary(ShowroomTestData.fakeId(Quote.SObjectType, 9));

    System.assertEquals(0, summary.lines.size(), 'A quote that does not exist contributes no lines');
    System.assertNotEquals(null, summary.currencyCode, 'The currency is set before the quote is read');
  }

  @IsTest
  static void testGetQuoteSummary_QuoteWithNoLines_ReturnsNoRows() {
    Quote quote = ShowroomTestData.quote();

    QuoteDocumentController.QuoteSummary summary = QuoteDocumentController.getQuoteSummary(quote.Id);

    System.assertEquals(0, summary.lines.size());
    System.assertNotEquals(null, summary.currencyCode);
  }

  @IsTest
  static void testGetQuoteSummary_ReturnsARowPerLineWithItsProductDetail() {
    Quote quote = ShowroomTestData.quote();
    ShowroomTestData.persistedLines(quote.Id);

    Test.startTest();
    QuoteDocumentController.QuoteSummary summary = QuoteDocumentController.getQuoteSummary(quote.Id);
    Test.stopTest();

    System.assertEquals(3, summary.lines.size(), 'All three persisted lines should print');

    Map<String, QuoteDocumentController.LineRow> byCode = new Map<String, QuoteDocumentController.LineRow>();
    for (QuoteDocumentController.LineRow row : summary.lines) {
      byCode.put(row.productCode, row);
    }

    QuoteDocumentController.LineRow bundle = byCode.get('TEST-BUNDLE');
    System.assertNotEquals(null, bundle, 'The bundle line should be present');
    System.assertEquals('Test Bundle', bundle.productName, 'The product name is dot-walked onto the row');
    System.assertEquals(1, bundle.quantity);
    System.assertEquals(1000, bundle.unitPrice);

    QuoteDocumentController.LineRow componentB = byCode.get('TEST-B');
    System.assertEquals(2, componentB.quantity);
    System.assertEquals(300, componentB.unitPrice);

    // The factory's lines are flat, so nothing nests and every row is top level.
    for (QuoteDocumentController.LineRow row : summary.lines) {
      System.assertEquals(false, row.isComponent, 'Flat test lines cannot produce a component row');
    }
  }

  @IsTest
  static void testGetQuoteSummary_NoDiscountAnywhere_HidesTheDiscountColumn() {
    Quote quote = ShowroomTestData.quote();
    ShowroomTestData.persistedLines(quote.Id);

    QuoteDocumentController.QuoteSummary summary = QuoteDocumentController.getQuoteSummary(quote.Id);

    System.assertEquals(false, summary.showDiscountColumn, 'An empty column must be dropped rather than printed blank');
    System.assertEquals(false, summary.showTax);
    System.assertEquals(false, summary.showShipping);
  }

  @IsTest
  static void testGetSignature_NullQuote_ReportsUnsigned() {
    QuoteDocumentController.SignatureBlock block = QuoteDocumentController.getSignature(null);

    System.assertEquals(false, block.signed);
    System.assertEquals(false, block.hasSignatureImage);
    System.assertEquals(null, block.signerName);
  }

  @IsTest
  static void testGetSignature_NoSignedToken_ReportsUnsigned() {
    Quote quote = ShowroomTestData.quote();
    ShowroomTestData.token(quote.Id);

    QuoteDocumentController.SignatureBlock block = QuoteDocumentController.getSignature(quote.Id);

    System.assertEquals(false, block.signed, 'An Active link is not an acceptance');
    System.assertEquals(false, block.hasSignatureImage);
  }

  @IsTest
  static void testGetSignature_SignedToken_ReturnsSignerAndStoredImage() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c token = ShowroomTestData.token(quote.Id);
    token.Status__c = 'Signed';
    token.Signer_Name__c = 'Test Signer';
    token.Signer_Email__c = 'signer@example.com';
    token.Signed_At__c = Datetime.now();
    token.Signature_Image__c = ShowroomTestData.pngDataUrl();
    update token;

    Test.startTest();
    QuoteDocumentController.SignatureBlock block = QuoteDocumentController.getSignature(quote.Id);
    Test.stopTest();

    System.assertEquals(true, block.signed);
    System.assertEquals('Test Signer', block.signerName);
    System.assertEquals('signer@example.com', block.signerEmail);
    System.assertNotEquals(null, block.signedAt, 'A signed block prints the date it was accepted');
    System.assertEquals(true, block.hasSignatureImage);
    System.assert(block.signatureImageUrl.startsWith('data:image/png;base64,'), 'The stored copy is the fallback when no file is filed: ' + block.signatureImageUrl);
  }

  @IsTest
  static void testGetSignature_RawBase64Image_IsGivenADataUrlPrefix() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c token = ShowroomTestData.token(quote.Id);
    token.Status__c = 'Signed';
    token.Signed_At__c = Datetime.now();
    // Stored without the data: prefix, which is the shape the controller has to repair before an img tag can use it.
    token.Signature_Image__c = ShowroomTestData.rawPng();
    update token;

    QuoteDocumentController.SignatureBlock block = QuoteDocumentController.getSignature(quote.Id);

    System.assertEquals(true, block.hasSignatureImage);
    System.assertEquals('data:image/png;base64,' + ShowroomTestData.rawPng(), block.signatureImageUrl);
  }

  @IsTest
  static void testGetSignature_SignedWithNoImage_StillReportsTheAcceptance() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c token = ShowroomTestData.token(quote.Id);
    token.Status__c = 'Signed';
    token.Signer_Name__c = 'Test Signer';
    token.Signed_At__c = Datetime.now();
    update token;

    QuoteDocumentController.SignatureBlock block = QuoteDocumentController.getSignature(quote.Id);

    System.assertEquals(true, block.signed, 'The acceptance stands even if no drawing was captured');
    System.assertEquals(false, block.hasSignatureImage);
    System.assertEquals(null, block.signatureImageUrl);
  }

  @IsTest
  static void testGetConfiguredBuilds_NullQuote_ReturnsNoBuilds() {
    List<QuoteDocumentController.ConfiguredBuild> builds = QuoteDocumentController.getConfiguredBuilds(null);

    System.assertNotEquals(null, builds, 'A list is always returned, never null');
    System.assertEquals(0, builds.size());
  }

  @IsTest
  static void testGetConfiguredBuilds_FlatLines_ReturnNoBuilds() {
    Quote quote = ShowroomTestData.quote();
    ShowroomTestData.persistedLines(quote.Id);

    Test.startTest();
    List<QuoteDocumentController.ConfiguredBuild> builds = QuoteDocumentController.getConfiguredBuilds(quote.Id);
    Test.stopTest();

    // A configured build is found structurally, as a line other lines hang off.
    System.assertEquals(0, builds.size(), 'Flat lines are not a configured bundle');
  }

  @IsTest
  static void testGetConfiguredBuilds_BundleHierarchy_ReturnsOneBuild() {
    Quote quote = ShowroomTestData.quote();
    QuoteDocumentController.linesForTest = bundleLines();

    Test.startTest();
    List<QuoteDocumentController.ConfiguredBuild> builds = QuoteDocumentController.getConfiguredBuilds(quote.Id);
    Test.stopTest();

    System.assertEquals(1, builds.size(), 'One root with children is one configured build');
    QuoteDocumentController.ConfiguredBuild build = builds[0];
    System.assertEquals('Test Bundle', build.productName);
    System.assertEquals('TEST-BUNDLE', build.productCode);
    System.assertEquals(false, build.hasImage, 'No snapshot was stamped, so no drawing is printed');
    // The seam substitutes only the structure query.
    System.assertEquals(0, build.items.size(), 'A root that exists only in memory has no payload to print');
  }

  @IsTest
  static void testGetConfiguredBuilds_RealRootLine_PrintsItsPayloadRows() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem realRoot = ShowroomTestData.persistedLines(quote.Id);

    // Structure comes from the seam, but the root carries a REAL line Id, so currentPayload has a record to derive from.
    Id childId = ShowroomTestData.fakeId(QuoteLineItem.SObjectType, 7);
    QuoteDocumentController.linesForTest = new List<QuoteLineItem>{
      lineWithId(realRoot.Id, ShowroomTestData.fakeId(Product2.SObjectType, 1), 'Test Bundle', 'TEST-BUNDLE', 1, null),
      lineWithId(childId, ShowroomTestData.fakeId(Product2.SObjectType, 2), 'Test Component A', 'TEST-A', 1, realRoot.Id)
    };

    Test.startTest();
    List<QuoteDocumentController.ConfiguredBuild> builds = QuoteDocumentController.getConfiguredBuilds(quote.Id);
    Test.stopTest();

    System.assertEquals(1, builds.size());
    System.assert(builds[0].items.size() > 0, 'A real root line should contribute at least its own row');
  }

  @IsTest
  static void testGetConfiguredBuilds_TwoBundles_ReturnOneBuildEach() {
    Quote quote = ShowroomTestData.quote();
    List<QuoteLineItem> lines = bundleLines();
    lines.addAll(secondBundleLines());
    QuoteDocumentController.linesForTest = lines;

    List<QuoteDocumentController.ConfiguredBuild> builds = QuoteDocumentController.getConfiguredBuilds(quote.Id);

    System.assertEquals(2, builds.size(), 'Each configured bundle gets its own block');
    Set<String> codes = new Set<String>();
    for (QuoteDocumentController.ConfiguredBuild build : builds) {
      codes.add(build.productCode);
    }
    System.assertEquals(new Set<String>{ 'TEST-BUNDLE', 'TEST-BUNDLE-2' }, codes);
  }

  @IsTest
  static void testGetConfiguredBuilds_RootWithNoChildren_IsNotABuild() {
    Quote quote = ShowroomTestData.quote();
    QuoteDocumentController.linesForTest = new List<QuoteLineItem>{ line(1, 'Standalone', 'TEST-SOLO', 1, null) };

    List<QuoteDocumentController.ConfiguredBuild> builds = QuoteDocumentController.getConfiguredBuilds(quote.Id);

    System.assertEquals(0, builds.size(), 'A lone line is a plain product, not a configured bundle');
  }

  private static List<QuoteLineItem> bundleLines() {
    Id parentId = ShowroomTestData.fakeId(QuoteLineItem.SObjectType, 1);
    return new List<QuoteLineItem>{
      line(1, 'Test Bundle', 'TEST-BUNDLE', 1, null),
      line(2, 'Test Component A', 'TEST-A', 1, parentId),
      line(3, 'Test Component B', 'TEST-B', 2, parentId)
    };
  }

  private static List<QuoteLineItem> secondBundleLines() {
    Id parentId = ShowroomTestData.fakeId(QuoteLineItem.SObjectType, 4);
    return new List<QuoteLineItem>{ line(4, 'Second Bundle', 'TEST-BUNDLE-2', 1, null), line(5, 'Test Component C', 'TEST-C', 1, parentId) };
  }

  // An in-memory quote line.
  private static QuoteLineItem line(Integer index, String productName, String productCode, Decimal quantity, Id parentId) {
    return lineWithId(
      ShowroomTestData.fakeId(QuoteLineItem.SObjectType, index),
      ShowroomTestData.fakeId(Product2.SObjectType, index),
      productName,
      productCode,
      quantity,
      parentId
    );
  }

  private static QuoteLineItem lineWithId(Id lineId, Id productId, String productName, String productCode, Decimal quantity, Id parentId) {
    Map<String, Object> fields = new Map<String, Object>{
      'attributes' => new Map<String, Object>{ 'type' => 'QuoteLineItem' },
      'Id' => lineId,
      'Product2Id' => productId,
      'Product2' => new Map<String, Object>{
        'attributes' => new Map<String, Object>{ 'type' => 'Product2' },
        'Id' => productId,
        'Name' => productName,
        'ProductCode' => productCode
      },
      'Quantity' => quantity,
      'ParentQuoteLineItemId' => parentId
    };
    return (QuoteLineItem) JSON.deserialize(JSON.serialize(fields), QuoteLineItem.class);
  }
}
