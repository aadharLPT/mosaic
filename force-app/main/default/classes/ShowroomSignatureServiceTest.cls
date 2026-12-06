// Developed by Aadhar Agarwal
// Unit tests for ShowroomSignatureService.

@IsTest
private class ShowroomSignatureServiceTest {
  private static ShowroomSignatureService.SignatureRequest requestFor(Showroom_Token__c link) {
    ShowroomSignatureService.SignatureRequest request = new ShowroomSignatureService.SignatureRequest();
    request.token = link.Token__c;
    request.signerName = 'Jane Buyer';
    request.signerEmail = 'jane@example.com';
    request.signatureImage = ShowroomTestData.pngDataUrl();
    return request;
  }

  @IsTest
  static void aNullRequestIsRefused() {
    String refusal = ShowroomSignatureService.record(null);
    Assert.areEqual('This link is no longer available.', refusal);
  }

  @IsTest
  static void aBlankTokenIsRefused() {
    ShowroomSignatureService.SignatureRequest request = new ShowroomSignatureService.SignatureRequest();
    request.token = '';
    String refusal = ShowroomSignatureService.record(request);
    Assert.areEqual('This link is no longer available.', refusal);
  }

  @IsTest
  static void anUnknownTokenIsRefused() {
    ShowroomSignatureService.SignatureRequest request = new ShowroomSignatureService.SignatureRequest();
    request.token = 'no-such-token';
    String refusal = ShowroomSignatureService.record(request);
    Assert.areEqual('This link is no longer available.', refusal);
  }

  @IsTest
  static void anExpiredLinkIsRefused() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    link.Expiry__c = Datetime.now().addDays(-1);
    update link;

    String refusal = ShowroomSignatureService.record(requestFor(link));

    Assert.areEqual('This link has expired.', refusal);
  }

  @IsTest
  static void aRevokedLinkIsRefusedAsUnavailable() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    link.Status__c = 'Revoked';
    update link;

    String refusal = ShowroomSignatureService.record(requestFor(link));

    Assert.areEqual('This link is no longer available.', refusal);
  }

  @IsTest
  static void aLinkAlreadyMarkedSignedIsRefusedByStatus() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    link.Status__c = 'Signed';
    link.Signed_At__c = Datetime.now();
    update link;

    String refusal = ShowroomSignatureService.record(requestFor(link));

    Assert.areEqual('This quote has already been signed.', refusal);
  }

  @IsTest
  static void aSuccessfulSignatureStampsTheLinkAndTheFingerprint() {
    Quote quote = ShowroomTestData.quote();
    QuoteLineItem root = ShowroomTestData.persistedLines(quote.Id);
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    Test.startTest();
    String refusal = ShowroomSignatureService.record(requestFor(link));
    Test.stopTest();

    Assert.isNull(refusal, 'Refusal: ' + refusal);
    Showroom_Token__c saved = [
      SELECT Status__c, Signature_Image__c, Signed_Configuration_Hash__c, OTP_Hash__c, OTP_Expires_At__c, OTP_Grant_Hash__c, OTP_Grant_Expires_At__c
      FROM Showroom_Token__c
      WHERE Id = :link.Id
    ];
    Assert.areEqual('Signed', saved.Status__c);
    Assert.isNotNull(saved.Signature_Image__c);
    Assert.isNotNull(saved.Signed_Configuration_Hash__c, 'The fingerprint of what was agreed to must be stamped at sign time');
    Assert.isNull(saved.OTP_Hash__c, 'A signed link needs no live passcode session');
    Assert.isNull(saved.OTP_Grant_Hash__c);
  }

  @IsTest
  static void fileSignatureOnQuoteFilesTheSignatureAsAQuoteFile() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    ShowroomSignatureService.record(requestFor(link));

    Test.startTest();
    ShowroomSignatureService.fileSignatureOnQuote(link.Id);
    Test.stopTest();

    List<ContentDocumentLink> links = [SELECT ContentDocumentId, ContentDocument.Title FROM ContentDocumentLink WHERE LinkedEntityId = :quote.Id];
    Assert.areEqual(1, links.size(), 'The signature should be filed once against the Quote');
    Assert.areEqual('Signature-' + quote.Id, links[0].ContentDocument.Title);
  }

  // Idempotent: the rep panel calls this on every open, so a second call must not duplicate.
  @IsTest
  static void fileSignatureOnQuoteIsIdempotent() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    ShowroomSignatureService.record(requestFor(link));

    Test.startTest();
    ShowroomSignatureService.fileSignatureOnQuote(link.Id);
    ShowroomSignatureService.fileSignatureOnQuote(link.Id);
    Test.stopTest();

    Integer count = [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :quote.Id];
    Assert.areEqual(1, count, 'Calling it twice must not create a second file');
  }

  @IsTest
  static void fileSignatureOnQuoteDoesNothingForAnUnsignedLink() {
    Quote quote = ShowroomTestData.quote();
    // Never signed, so Signature_Image__c and Signed_At__c are both blank.
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    ShowroomSignatureService.fileSignatureOnQuote(link.Id);

    Integer count = [SELECT COUNT() FROM ContentDocumentLink WHERE LinkedEntityId = :quote.Id];
    Assert.areEqual(0, count, 'Nothing to file for a link that was never signed');
  }

  @IsTest
  static void fileSignatureOnQuoteDoesNothingForAnUnknownToken() {
    // Must not throw for a bogus Id, since the rep panel calls this defensively on every open.
    ShowroomSignatureService.fileSignatureOnQuote(ShowroomTestData.fakeId(Showroom_Token__c.SObjectType, 1));
  }
}
