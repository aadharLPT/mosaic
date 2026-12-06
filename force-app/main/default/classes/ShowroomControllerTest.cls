// Developed by Aadhar Agarwal
// Unit tests for ShowroomController.

@IsTest
private class ShowroomControllerTest {
  private static final String KNOWN_CODE = '424242';

  private static String hashOf(String tokenValue, String secret) {
    return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(tokenValue + ':' + secret)));
  }

  // Asserts that a view carries no trace of the quote behind it.
  private static void assertNothingLeaked(ShowroomController.ShowroomView view, String context) {
    Assert.isFalse(view.valid, context + ': the view must not be valid');
    Assert.areEqual(0, view.products.size(), context + ': no products may be disclosed');
    Assert.areEqual(0, view.lines.size(), context + ': no line items may be disclosed');
    Assert.areEqual(0, view.grandTotal, context + ': no total may be disclosed');
    Assert.isNull(view.quoteNumber, context + ': the quote number may not be disclosed');
    Assert.isNull(view.accountName, context + ': the account name may not be disclosed');
  }

  @IsTest
  static void anUnknownTokenDisclosesNothing() {
    ShowroomController.ShowroomView view = ShowroomController.getShowroom('no-such-token', null);

    assertNothingLeaked(view, 'unknown token');
    Assert.areEqual('This link is no longer available.', view.unavailableReason);
  }

  // A missing token and an expired one produce the same wording.
  @IsTest
  static void aBlankTokenIsTreatedLikeAnUnknownOne() {
    ShowroomController.ShowroomView view = ShowroomController.getShowroom(null, null);
    assertNothingLeaked(view, 'blank token');
  }

  @IsTest
  static void anExpiredLinkDisclosesNothing() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    link.Expiry__c = Datetime.now().addDays(-1);
    update link;

    ShowroomController.ShowroomView view = ShowroomController.getShowroom(link.Token__c, null);

    assertNothingLeaked(view, 'expired link');
    Assert.areEqual('This link has expired.', view.unavailableReason);
  }

  @IsTest
  static void aRevokedLinkDisclosesNothing() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    link.Status__c = 'Revoked';
    update link;

    ShowroomController.ShowroomView view = ShowroomController.getShowroom(link.Token__c, null);

    assertNothingLeaked(view, 'revoked link');
  }

  @IsTest
  static void aValidLinkShowsTheConfiguredProductAndItsLines() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    ShowroomController.ShowroomView view = ShowroomController.getShowroom(link.Token__c, null);

    Assert.isTrue(view.valid, 'A good link should open: ' + view.unavailableReason);
    Assert.areEqual(1, view.products.size(), 'One configured bundle was created');
    Assert.areEqual(3, view.lines.size(), 'The bundle line plus its two components');
    // 1000 + 200 + (2 x 300)
    Assert.areEqual(1800, view.grandTotal, 'The total must equal the rows shown');
    Assert.areEqual('Test Account', view.accountName);
    Assert.isNotNull(view.quoteNumber);
  }

  // The bundle's own line is flagged by the server.
  @IsTest
  static void theBundleLineIsMarkedAsSuch() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    ShowroomController.ShowroomView view = ShowroomController.getShowroom(link.Token__c, null);

    Integer bundles = 0;
    for (ShowroomController.ShowroomLine line : view.lines) {
      if (line.isBundle) {
        bundles++;
      }
    }
    Assert.areEqual(1, bundles, 'Exactly one row should be flagged as the bundle');
  }

  @IsTest
  static void aQuoteWithNothingConfiguredSaysSo() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    ShowroomController.ShowroomView view = ShowroomController.getShowroom(link.Token__c, null);

    Assert.isFalse(view.valid);
    Assert.isTrue(view.unavailableReason.contains('no configured product'), 'Reason: ' + view.unavailableReason);
  }

  // Nothing about the quote may cross the wire before a passcode is verified.
  @IsTest
  static void aPasscodeLinkDisclosesNothingBeforeVerification() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');

    ShowroomController.ShowroomView view = ShowroomController.getShowroom(link.Token__c, null);

    assertNothingLeaked(view, 'passcode challenge');
    Assert.isTrue(view.otpChallenge, 'The page should show a code form, not an error');
    Assert.isNull(view.unavailableReason, 'A challenge is a step, not a dead end');
    Assert.areEqual('b•••@e•••.com', view.otpHint, 'The hint should be masked');
  }

  @IsTest
  static void aForgedGrantDoesNotOpenAPasscodeLink() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');

    ShowroomController.ShowroomView view = ShowroomController.getShowroom(link.Token__c, 'invented-grant');

    assertNothingLeaked(view, 'forged grant');
    Assert.isTrue(view.otpChallenge);
  }

  @IsTest
  static void verifyingAPasscodeReturnsTheGrantAndTheUnlockedPage() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    link.OTP_Hash__c = hashOf(link.Token__c, KNOWN_CODE);
    link.OTP_Expires_At__c = Datetime.now().addMinutes(10);
    update link;

    ShowroomController.VerifyResult result = ShowroomController.verifyPasscode(link.Token__c, KNOWN_CODE);

    Assert.isTrue(result.verified, 'The correct code should verify: ' + result.message);
    Assert.isNotNull(result.grant);
    Assert.isNotNull(result.view, 'The page should come back with the verdict, not a round trip');
    Assert.isTrue(result.view.valid);
    Assert.areEqual(1, result.view.products.size());

    // The grant then opens the page on its own.
    ShowroomController.ShowroomView reopened = ShowroomController.getShowroom(link.Token__c, result.grant);
    Assert.isTrue(reopened.valid, 'The grant should reopen the link without a new code');
  }

  @IsTest
  static void aWrongPasscodeIsRefusedWithoutDisclosingAnything() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    link.OTP_Hash__c = hashOf(link.Token__c, KNOWN_CODE);
    link.OTP_Expires_At__c = Datetime.now().addMinutes(10);
    update link;

    ShowroomController.VerifyResult result = ShowroomController.verifyPasscode(link.Token__c, '999999');

    Assert.isFalse(result.verified);
    Assert.isNull(result.view, 'A failed check must not carry the page with it');
    Assert.isNull(result.grant);
  }

  @IsTest
  static void requestingAPasscodeOnAnOpenLinkIsRefused() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    ShowroomOtpService.SendOutcome outcome = ShowroomController.requestPasscode(link.Token__c);

    Assert.isFalse(outcome.sent, 'There is nothing to protect on an open link');
  }

  @IsTest
  static void requestingAPasscodeOnAnUnknownLinkIsRefused() {
    ShowroomOtpService.SendOutcome outcome = ShowroomController.requestPasscode('no-such-token');
    Assert.isFalse(outcome.sent);
  }

  @IsTest
  static void requestingAPasscodeSendsOne() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');

    Test.startTest();
    ShowroomOtpService.SendOutcome outcome = ShowroomController.requestPasscode(link.Token__c);
    Test.stopTest();

    Assert.isTrue(outcome.sent, 'Message: ' + outcome.message);
  }

  @IsTest
  static void verifyingOnAnOpenLinkIsRefused() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    ShowroomController.VerifyResult result = ShowroomController.verifyPasscode(link.Token__c, '1');

    Assert.isFalse(result.verified);
  }

  @IsTest
  static void verifyingAnUnknownLinkIsRefused() {
    ShowroomController.VerifyResult result = ShowroomController.verifyPasscode('nope', '123456');
    Assert.isFalse(result.verified);
  }

  @IsTest
  static void signingRecordsAcceptanceAndAcceptsTheQuote() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    Test.startTest();
    ShowroomController.SignatureResult result = ShowroomController.submitSignature(link.Token__c, null, 'Jane Buyer', 'jane@example.com', true, ShowroomTestData.pngDataUrl());
    Test.stopTest();

    Assert.isTrue(result.accepted, 'Message: ' + result.message);
    Showroom_Token__c saved = [SELECT Status__c, Signed_At__c, Signer_Name__c, Signer_Email__c, Signature_Image__c FROM Showroom_Token__c WHERE Id = :link.Id];
    Assert.areEqual('Signed', saved.Status__c);
    Assert.isNotNull(saved.Signed_At__c);
    Assert.areEqual('Jane Buyer', saved.Signer_Name__c);
    Assert.areEqual('jane@example.com', saved.Signer_Email__c);
    Assert.isNotNull(saved.Signature_Image__c, 'The signature is the durable evidence');
    Assert.areEqual('Accepted', [SELECT Status FROM Quote WHERE Id = :quote.Id].Status);
  }

  @IsTest
  static void everyMissingFieldIsRefusedWithItsOwnMessage() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    String png = ShowroomTestData.pngDataUrl();

    Assert.isFalse(ShowroomController.submitSignature(link.Token__c, null, '', 'a@b.com', true, png).accepted, 'A missing name must be refused');
    Assert.isFalse(ShowroomController.submitSignature(link.Token__c, null, 'A', '', true, png).accepted, 'A missing email must be refused');
    Assert.isFalse(ShowroomController.submitSignature(link.Token__c, null, 'A', 'a@b.com', false, png).accepted, 'An unticked agreement must be refused');
    Assert.isFalse(ShowroomController.submitSignature(link.Token__c, null, 'A', 'a@b.com', true, '').accepted, 'A missing signature must be refused');
    Assert.areEqual('Draft', [SELECT Status FROM Quote WHERE Id = :quote.Id].Status, 'None of those should have touched the quote');
  }

  // Acceptance is the more consequential act of the two, so the gate must cover it too.
  @IsTest
  static void aPasscodeLinkCannotBeSignedWithoutTheGrant() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');

    ShowroomController.SignatureResult result = ShowroomController.submitSignature(link.Token__c, null, 'Jane', 'jane@example.com', true, ShowroomTestData.pngDataUrl());

    Assert.isFalse(result.accepted);
    Assert.isTrue(result.message.contains('passcode'), 'Message: ' + result.message);
  }

  @IsTest
  static void aRevokedLinkCannotBeSigned() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    link.Status__c = 'Revoked';
    update link;

    ShowroomController.SignatureResult result = ShowroomController.submitSignature(link.Token__c, null, 'Jane', 'jane@example.com', true, ShowroomTestData.pngDataUrl());

    Assert.isFalse(result.accepted);
  }

  // Signed state belongs to the quote, so a second link minted after acceptance must not offer a fresh signature pad.
  @IsTest
  static void aNewLinkOnAnAcceptedQuoteShowsSignedAndCannotBeSignedAgain() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c first = ShowroomTestData.token(quote.Id);

    Test.startTest();
    ShowroomController.submitSignature(first.Token__c, null, 'Jane Buyer', 'jane@example.com', true, ShowroomTestData.pngDataUrl());
    Test.stopTest();

    Showroom_Token__c second = ShowroomTestData.token(quote.Id);
    ShowroomController.ShowroomView view = ShowroomController.getShowroom(second.Token__c, null);

    Assert.isTrue(view.valid, 'The quote should still be readable');
    Assert.isTrue(view.alreadySigned, 'The new link must know the quote is already signed');
    Assert.areEqual('Jane Buyer', view.signerName, 'It should name the original signer');
    Assert.isNotNull(view.signedAt);

    ShowroomController.SignatureResult again = ShowroomController.submitSignature(second.Token__c, null, 'Impostor', 'x@y.com', true, ShowroomTestData.pngDataUrl());
    Assert.isFalse(again.accepted, 'A second signature must be refused');
    Assert.areEqual('Jane Buyer', [SELECT Signer_Name__c FROM Showroom_Token__c WHERE Id = :first.Id].Signer_Name__c, 'The original signature must be untouched');
  }

  // The revised-quote case: an explicit re-acceptance link offers a signature pad despite the earlier signature, and the quote steps back from Accepted.
  @IsTest
  static void aReAcceptanceLinkAsksForAFreshSignatureAndResetsTheQuote() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c first = ShowroomTestData.token(quote.Id);

    Test.startTest();
    ShowroomController.submitSignature(first.Token__c, null, 'Jane Buyer', 'jane@example.com', true, ShowroomTestData.pngDataUrl());
    ShowroomLinkGenerator.Result revised = ShowroomLinkGenerator.generateLink(quote.Id, false, null, true, true);
    Test.stopTest();

    Assert.areEqual('Presented', [SELECT Status FROM Quote WHERE Id = :quote.Id].Status, 'A quote awaiting re-acceptance is no longer Accepted');

    ShowroomController.ShowroomView view = ShowroomController.getShowroom(revised.token, null);
    Assert.isTrue(view.valid);
    Assert.isFalse(view.alreadySigned, 'A re-acceptance link must offer a signature pad, not the old confirmation');

    ShowroomController.SignatureResult signed = ShowroomController.submitSignature(revised.token, null, 'Jane Buyer', 'jane@example.com', true, ShowroomTestData.pngDataUrl());
    Assert.isTrue(signed.accepted, 'It should be signable: ' + signed.message);
    Assert.areEqual('Accepted', [SELECT Status FROM Quote WHERE Id = :quote.Id].Status);

    // The original signature is history, not something to overwrite.
    Assert.isNotNull([SELECT Signed_At__c FROM Showroom_Token__c WHERE Id = :first.Id].Signed_At__c, 'The first acceptance must be preserved');
  }

  // Ticking re-acceptance on a quote nobody has signed must not disturb its status.
  @IsTest
  static void reAcceptanceOnAnUnsignedQuoteLeavesTheStatusAlone() {
    Quote quote = ShowroomTestData.quote();

    Test.startTest();
    ShowroomLinkGenerator.generateLink(quote.Id, false, null, true, true);
    Test.stopTest();

    Assert.areEqual('Draft', [SELECT Status FROM Quote WHERE Id = :quote.Id].Status, 'There was no acceptance to supersede');
  }

  // Locking a customer out of the quote they just accepted would be hostile.
  @IsTest
  static void aSignedLinkStillOpens() {
    Quote quote = ShowroomTestData.quote();
    ShowroomController.linesForTest = ShowroomTestData.inMemoryBundle();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    Test.startTest();
    ShowroomController.submitSignature(link.Token__c, null, 'Jane Buyer', 'jane@example.com', true, ShowroomTestData.pngDataUrl());
    Test.stopTest();

    ShowroomController.ShowroomView view = ShowroomController.getShowroom(link.Token__c, null);

    Assert.isTrue(view.valid, 'A signed link should still show the quote');
    Assert.isTrue(view.alreadySigned);
    Assert.areEqual(1, view.products.size());
  }

  @IsTest
  static void signingAnUnknownLinkIsRefused() {
    ShowroomController.SignatureResult result = ShowroomController.submitSignature('no-such-token', null, 'Jane', 'jane@example.com', true, ShowroomTestData.pngDataUrl());
    Assert.isFalse(result.accepted);
  }
}
