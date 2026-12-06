// Developed by Aadhar Agarwal
// Unit tests for ShowroomOtpService.

@IsTest
private class ShowroomOtpServiceTest {
  private static final String KNOWN_CODE = '424242';

  // Mirrors the service's own salted digest, so a test can present a code it knows.
  private static String hashOf(String tokenValue, String secret) {
    return EncodingUtil.convertToHex(Crypto.generateDigest('SHA-256', Blob.valueOf(tokenValue + ':' + secret)));
  }

  private static Showroom_Token__c reload(Id tokenId) {
    return [
      SELECT Token__c, OTP_Hash__c, OTP_Expires_At__c, OTP_Attempts__c, OTP_Sent_Count__c, OTP_Grant_Hash__c, OTP_Grant_Expires_At__c, Recipient_Email__c
      FROM Showroom_Token__c
      WHERE Id = :tokenId
    ];
  }

  @IsTest
  static void sendPasscodeStoresAHashAndNeverThePlaintext() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');

    Test.startTest();
    ShowroomOtpService.SendOutcome outcome = ShowroomOtpService.sendPasscode(link);
    Test.stopTest();

    Assert.isTrue(outcome.sent, 'The passcode should have been sent');
    Assert.areEqual('b•••@e•••.com', outcome.maskedRecipient, 'Recipient should be masked');

    Showroom_Token__c saved = reload(link.Id);
    Assert.areEqual(64, saved.OTP_Hash__c.length(), 'A SHA-256 hex digest is 64 characters');
    Assert.isTrue(saved.OTP_Expires_At__c > Datetime.now(), 'The code should expire in the future');
    Assert.areEqual(0, saved.OTP_Attempts__c, 'A fresh code starts with no failed attempts');
    Assert.areEqual(1, saved.OTP_Sent_Count__c, 'The send should be counted');
  }

  @IsTest
  static void sendPasscodeRefusesWithNoRecipient() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, null);

    ShowroomOtpService.SendOutcome outcome = ShowroomOtpService.sendPasscode(link);

    Assert.isFalse(outcome.sent, 'A link with nowhere to send cannot issue a passcode');
    Assert.isTrue(outcome.message.contains('no email address'), 'The message should name the missing address: ' + outcome.message);
  }

  @IsTest
  static void sendPasscodeStopsAtTheResendCap() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    // Already at the cap, so the very next request is the one that must be refused.
    link.OTP_Sent_Count__c = 10;
    update link;

    ShowroomOtpService.SendOutcome outcome = ShowroomOtpService.sendPasscode(reload(link.Id));

    Assert.isFalse(outcome.sent, 'The cap must stop the link being used as a mail cannon');
    Assert.isTrue(outcome.message.contains('Too many'), 'The message should say why: ' + outcome.message);
  }

  @IsTest
  static void correctCodeVerifiesAndMintsAGrant() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    link.OTP_Hash__c = hashOf(link.Token__c, KNOWN_CODE);
    link.OTP_Expires_At__c = Datetime.now().addMinutes(10);
    link.OTP_Attempts__c = 0;
    update link;

    ShowroomOtpService.VerifyOutcome outcome = ShowroomOtpService.verifyPasscode(reload(link.Id), KNOWN_CODE);

    Assert.isTrue(outcome.verified, 'The correct code should verify');
    Assert.isNotNull(outcome.grant, 'A grant should be issued');

    Showroom_Token__c saved = reload(link.Id);
    Assert.isNotNull(saved.OTP_Grant_Hash__c, 'The grant hash should be stored');
    Assert.isTrue(saved.OTP_Grant_Expires_At__c > Datetime.now(), 'The grant should be live');
    Assert.isNull(saved.OTP_Hash__c, 'A used code must be consumed, not left reusable');
  }

  @IsTest
  static void aVerifiedGrantOpensTheLinkAndAForgedOneDoesNot() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    link.OTP_Hash__c = hashOf(link.Token__c, KNOWN_CODE);
    link.OTP_Expires_At__c = Datetime.now().addMinutes(10);
    update link;

    ShowroomOtpService.VerifyOutcome outcome = ShowroomOtpService.verifyPasscode(reload(link.Id), KNOWN_CODE);
    Showroom_Token__c saved = reload(link.Id);

    Assert.isTrue(ShowroomOtpService.grantIsValid(saved, outcome.grant), 'The issued grant should open the link');
    Assert.isFalse(ShowroomOtpService.grantIsValid(saved, 'not-a-real-grant'), 'An invented grant must never open the link');
    Assert.isFalse(ShowroomOtpService.grantIsValid(saved, null), 'A missing grant must never open the link');
  }

  @IsTest
  static void anExpiredGrantIsRejected() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    link.OTP_Grant_Hash__c = hashOf(link.Token__c, 'some-grant');
    link.OTP_Grant_Expires_At__c = Datetime.now().addHours(-1);
    update link;

    Assert.isFalse(ShowroomOtpService.grantIsValid(reload(link.Id), 'some-grant'), 'A grant past its expiry must not open the link');
  }

  @IsTest
  static void wrongCodeBurnsAnAttemptAndReportsWhatIsLeft() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    link.OTP_Hash__c = hashOf(link.Token__c, KNOWN_CODE);
    link.OTP_Expires_At__c = Datetime.now().addMinutes(10);
    link.OTP_Attempts__c = 0;
    update link;

    ShowroomOtpService.VerifyOutcome outcome = ShowroomOtpService.verifyPasscode(reload(link.Id), '000000');

    Assert.isFalse(outcome.verified, 'A wrong code must not verify');
    Assert.isTrue(outcome.message.contains('4 attempts left'), 'The customer should be told what remains: ' + outcome.message);
    Assert.areEqual(1, reload(link.Id).OTP_Attempts__c, 'The attempt should be counted');
  }

  @IsTest
  static void theCodeIsBurnedOnTheLastFailedAttempt() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    link.OTP_Hash__c = hashOf(link.Token__c, KNOWN_CODE);
    link.OTP_Expires_At__c = Datetime.now().addMinutes(10);
    // One short of the cap, so this attempt is the one that exhausts it.
    link.OTP_Attempts__c = 4;
    update link;

    ShowroomOtpService.VerifyOutcome outcome = ShowroomOtpService.verifyPasscode(reload(link.Id), '000000');

    Assert.isFalse(outcome.verified, 'The wrong code must not verify');
    Showroom_Token__c saved = reload(link.Id);
    Assert.isNull(saved.OTP_Hash__c, 'The code must be destroyed, not left live behind an exhausted counter');
    // The correct code is now worthless too, which is the point of burning it.
    Assert.isFalse(ShowroomOtpService.verifyPasscode(saved, KNOWN_CODE).verified, 'Even the right code must fail once the attempts are spent');
  }

  @IsTest
  static void anExpiredCodeIsRejected() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');
    link.OTP_Hash__c = hashOf(link.Token__c, KNOWN_CODE);
    link.OTP_Expires_At__c = Datetime.now().addMinutes(-1);
    update link;

    ShowroomOtpService.VerifyOutcome outcome = ShowroomOtpService.verifyPasscode(reload(link.Id), KNOWN_CODE);

    Assert.isFalse(outcome.verified, 'An expired code must not verify');
    Assert.isTrue(outcome.message.contains('expired'), 'The message should say it expired: ' + outcome.message);
  }

  @IsTest
  static void verifyingBeforeRequestingIsRefused() {
    Quote quote = ShowroomTestData.quote();
    Showroom_Token__c link = ShowroomTestData.token(quote.Id, true, 'buyer@example.com');

    ShowroomOtpService.VerifyOutcome outcome = ShowroomOtpService.verifyPasscode(reload(link.Id), KNOWN_CODE);

    Assert.isFalse(outcome.verified, 'There is no code to check yet');
    Assert.isTrue(outcome.message.contains('Request a passcode'), 'The message should point at the next step: ' + outcome.message);
  }

  // The mask hides the domain as well as the local part, so a leaked link cannot reveal which company the quote belongs to.
  @IsTest
  static void maskEmailHidesBothHalvesAndSurvivesRubbish() {
    Assert.areEqual('a•••@e•••.com', ShowroomOtpService.maskEmail('aadhar@example.com'));
    // A multi-part TLD masks everything before the last dot.
    Assert.areEqual('j•••@a•••.uk', ShowroomOtpService.maskEmail('jo@acme.co.uk'));
    Assert.areEqual('your email address', ShowroomOtpService.maskEmail(null));
    Assert.areEqual('your email address', ShowroomOtpService.maskEmail('not-an-email'));
  }
}
