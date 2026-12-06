// Developed by Aadhar Agarwal
// Unit tests for ShowroomLinkGenerator.

@IsTest
private class ShowroomLinkGeneratorTest {
  @IsTest
  static void generatesAnUnguessableTokenAndAWellFormedUrl() {
    Quote quote = ShowroomTestData.quote();

    ShowroomLinkGenerator.Result result = ShowroomLinkGenerator.generateLink(quote.Id, false, null, false, false);

    Assert.areEqual(36, result.token.length(), 'The token should be a 36-character GUID');
    Assert.isTrue(result.url.endsWith('/showroom?t=' + result.token), 'URL: ' + result.url);
    Assert.isTrue(result.expiresAt > Datetime.now(), 'A new link should not arrive expired');
    Assert.isFalse(result.otpRequired, 'No passcode was asked for');
  }

  @IsTest
  static void twoLinksNeverShareAToken() {
    Quote quote = ShowroomTestData.quote();

    ShowroomLinkGenerator.Result first = ShowroomLinkGenerator.generateLink(quote.Id, false, null, true, false);
    ShowroomLinkGenerator.Result second = ShowroomLinkGenerator.generateLink(quote.Id, false, null, true, false);

    Assert.areNotEqual(first.token, second.token, 'A predictable token would defeat the entire access model');
  }

  // Reuse is the default, so a rep pressing the button twice does not invalidate a URL they have already emailed.
  @IsTest
  static void reusesTheExistingLinkByDefault() {
    Quote quote = ShowroomTestData.quote();
    ShowroomLinkGenerator.Result first = ShowroomLinkGenerator.generateLink(quote.Id, false, null, false, false);

    ShowroomLinkGenerator.Result again = ShowroomLinkGenerator.generateLink(quote.Id, false, null, false, false);

    Assert.areEqual(first.token, again.token, 'The same link should come back');
  }

  @IsTest
  static void forceNewMintsASeparateLink() {
    Quote quote = ShowroomTestData.quote();
    ShowroomLinkGenerator.Result first = ShowroomLinkGenerator.generateLink(quote.Id, false, null, false, false);

    ShowroomLinkGenerator.Result fresh = ShowroomLinkGenerator.generateLink(quote.Id, false, null, true, false);

    Assert.areNotEqual(first.token, fresh.token, 'forceNew should mint a separate link');
  }

  // Reuse once handed back an unprotected link to a rep who had just asked for a passcode, discarding a security choice and reporting success.
  @IsTest
  static void askingForAPasscodeNeverReusesAnUnprotectedLink() {
    Quote quote = ShowroomTestData.quote();
    ShowroomLinkGenerator.Result open = ShowroomLinkGenerator.generateLink(quote.Id, false, null, false, false);

    ShowroomLinkGenerator.Result protectedLink = ShowroomLinkGenerator.generateLink(quote.Id, true, 'buyer@example.com', false, false);

    Assert.areNotEqual(open.token, protectedLink.token, 'It must not hand back the open link');
    Assert.isTrue(protectedLink.otpRequired, 'The new link must actually require a passcode');
    // In full, not masked: this class is reachable only by the rep, who typed the address here.
    Assert.areEqual('buyer@example.com', protectedLink.recipientEmail);
  }

  @IsTest
  static void aDifferentRecipientIsADifferentLink() {
    Quote quote = ShowroomTestData.quote();
    ShowroomLinkGenerator.Result first = ShowroomLinkGenerator.generateLink(quote.Id, true, 'one@example.com', false, false);

    ShowroomLinkGenerator.Result other = ShowroomLinkGenerator.generateLink(quote.Id, true, 'two@example.com', false, false);

    Assert.areNotEqual(first.token, other.token, 'A link to someone else is a different link');
  }

  @IsTest
  static void matchingSettingsReuseTheProtectedLink() {
    Quote quote = ShowroomTestData.quote();
    ShowroomLinkGenerator.Result first = ShowroomLinkGenerator.generateLink(quote.Id, true, 'buyer@example.com', false, false);

    ShowroomLinkGenerator.Result again = ShowroomLinkGenerator.generateLink(quote.Id, true, 'buyer@example.com', false, false);

    Assert.areEqual(first.token, again.token, 'Same settings should reuse the same link');
  }

  // Minting a passcode link with nowhere to send it would produce a link nobody can ever open.
  @IsTest
  static void refusesAPasscodeLinkWithNoRecipient() {
    Quote quote = ShowroomTestData.quote();

    try {
      ShowroomLinkGenerator.generateLink(quote.Id, true, null, true, false);
      Assert.fail('A passcode link with no destination should be refused');
    } catch (Exception e) {
      Assert.isTrue(e instanceof AuraHandledException, 'Expected a handled error, got ' + e.getTypeName());
    }
  }

  @IsTest
  static void rejectsAMalformedRecipient() {
    Quote quote = ShowroomTestData.quote();

    try {
      ShowroomLinkGenerator.generateLink(quote.Id, true, 'not-an-email', true, false);
      Assert.fail('A malformed address should be refused');
    } catch (Exception e) {
      Assert.isTrue(e instanceof AuraHandledException, 'Expected a handled error, got ' + e.getTypeName());
    }
  }

  // The panel calls this on open, so it must never create anything.
  @IsTest
  static void getExistingLinkReadsWithoutMinting() {
    Quote quote = ShowroomTestData.quote();
    Assert.isNull(ShowroomLinkGenerator.getExistingLink(quote.Id), 'A quote with no links should report none');
    Assert.areEqual(0, [SELECT COUNT() FROM Showroom_Token__c], 'Merely looking must not mint a link');

    ShowroomLinkGenerator.Result minted = ShowroomLinkGenerator.generateLink(quote.Id, false, null, false, false);

    ShowroomLinkGenerator.Result found = ShowroomLinkGenerator.getExistingLink(quote.Id);
    Assert.areEqual(minted.token, found.token, 'It should find the existing link');
    Assert.areEqual(1, [SELECT COUNT() FROM Showroom_Token__c], 'Still exactly one link');
  }

  @IsTest
  static void listLinksReportsTheEffectiveStateNotTheStoredOne() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c live = ShowroomTestData.token(quote.Id);
    // Status stays 'Active' after the date passes.
    Showroom_Token__c stale = ShowroomTestData.token(quote.Id);
    stale.Expiry__c = Datetime.now().addDays(-1);
    update stale;

    Map<Id, ShowroomLinkGenerator.LinkSummary> byId = new Map<Id, ShowroomLinkGenerator.LinkSummary>();
    for (ShowroomLinkGenerator.LinkSummary summary : ShowroomLinkGenerator.listLinks(quote.Id)) {
      byId.put(summary.recordId, summary);
    }

    Assert.areEqual('Active', byId.get(live.Id).status);
    Assert.isTrue(byId.get(live.Id).isLive);
    Assert.areEqual('Expired', byId.get(stale.Id).status, 'A past-dated link is not Active');
    Assert.isFalse(byId.get(stale.Id).isLive);
  }

  @IsTest
  static void revokingClosesTheLinkAndWipesItsPasscodeSession() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    link.OTP_Grant_Hash__c = 'a-grant-hash';
    link.OTP_Grant_Expires_At__c = Datetime.now().addHours(2);
    update link;

    ShowroomLinkGenerator.LinkSummary summary = ShowroomLinkGenerator.revokeLink(link.Id);

    Assert.areEqual('Revoked', summary.status);
    Assert.isFalse(summary.isLive);
    Showroom_Token__c saved = [SELECT Status__c, OTP_Grant_Hash__c, OTP_Hash__c FROM Showroom_Token__c WHERE Id = :link.Id];
    Assert.areEqual('Revoked', saved.Status__c);
    Assert.isNull(saved.OTP_Grant_Hash__c, 'A grant in someone browser must not outlive the link it opened');
  }

  // Signed is the record of what the customer accepted, and must not be overwritten.
  @IsTest
  static void aSignedLinkCannotBeRevoked() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    link.Status__c = 'Signed';
    link.Signed_At__c = Datetime.now();
    update link;

    try {
      ShowroomLinkGenerator.revokeLink(link.Id);
      Assert.fail('A signed link should not be revocable');
    } catch (Exception e) {
      Assert.isTrue(e instanceof AuraHandledException, 'Got ' + e.getTypeName());
    }
  }

  // Deleting a live link would be an invisible revocation, so revoking first is a deliberate two-step.
  @IsTest
  static void aLiveLinkCannotBeDeletedButADeadOneCan() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);

    try {
      ShowroomLinkGenerator.deleteLink(link.Id);
      Assert.fail('A live link should not be deletable');
    } catch (Exception e) {
      Assert.isTrue(e instanceof AuraHandledException, 'Got ' + e.getTypeName());
    }
    Assert.areEqual(1, [SELECT COUNT() FROM Showroom_Token__c], 'It should still be there');

    ShowroomLinkGenerator.revokeLink(link.Id);
    ShowroomLinkGenerator.deleteLink(link.Id);

    Assert.areEqual(0, [SELECT COUNT() FROM Showroom_Token__c], 'A revoked link can be cleared');
  }

  @IsTest
  static void aSignedLinkCannotBeDeleted() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id);
    link.Status__c = 'Signed';
    update link;

    try {
      ShowroomLinkGenerator.deleteLink(link.Id);
      Assert.fail('Signed links are evidence and must be kept');
    } catch (Exception e) {
      Assert.isTrue(e instanceof AuraHandledException, 'Got ' + e.getTypeName());
    }
  }

  @IsTest
  static void deletingAnUnknownLinkIsHarmless() {
    // A double-click from the panel must not produce an error the second time.
    ShowroomLinkGenerator.deleteLink(null);
  }

  // The Flow-facing entry point, which shares one minting path with the LWC one.
  @IsTest
  static void theInvocableMintsInBulk() {
    Quote first = ShowroomTestData.quote();
    Quote second = ShowroomTestData.quote();
    ShowroomLinkGenerator.Request a = new ShowroomLinkGenerator.Request();
    a.quoteId = first.Id;
    ShowroomLinkGenerator.Request b = new ShowroomLinkGenerator.Request();
    b.quoteId = second.Id;
    b.expiryDays = 7;

    List<ShowroomLinkGenerator.Result> results = ShowroomLinkGenerator.generate(new List<ShowroomLinkGenerator.Request>{ a, b });

    Assert.areEqual(2, results.size());
    Assert.areNotEqual(results[0].token, results[1].token);
    Assert.isTrue(results[1].expiresAt < Datetime.now().addDays(8), 'The requested 7-day expiry should be honoured');
  }
}
