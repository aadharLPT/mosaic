// Developed by Aadhar Agarwal
// Sends and verifies the one-time passcode that protects a Virtual Showroom link.

// Without sharing on purpose: runs for the site guest and only touches the token's own passcode fields.
public without sharing class ShowroomOtpService {
  // Short by design: a passcode that lives as long as the link is barely a second factor.
  @TestVisible
  private static final Integer CODE_TTL_MINUTES = 10;

  // Five guesses against a million combinations; the code is burned on the fifth failure.
  @TestVisible
  private static final Integer MAX_ATTEMPTS = 5;

  // Generous for a customer who mistypes or loses the mail, useless as a mail cannon.
  @TestVisible
  private static final Integer MAX_SENDS = 10;

  // Long enough to read a quote without re-challenging, far shorter than the link itself.
  @TestVisible
  private static final Integer GRANT_TTL_HOURS = 2;

  // Outcome of asking for a code.
  public class SendOutcome {
    @AuraEnabled
    public Boolean sent = false;
    @AuraEnabled
    public String message;
    // Enough for the right person to know which inbox, useless to anyone else.
    @AuraEnabled
    public String maskedRecipient;
  }

  // Outcome of submitting a code.
  public class VerifyOutcome {
    @AuraEnabled
    public Boolean verified = false;
    @AuraEnabled
    public String message;
    @AuraEnabled
    public String grant;
  }

  // Issues a fresh passcode and mails it to the address the rep fixed on the token.
  public static SendOutcome sendPasscode(Showroom_Token__c link) {
    SendOutcome outcome = new SendOutcome();

    if (String.isBlank(link.Recipient_Email__c)) {
      // Generation refuses to enable the gate without a destination, so reaching here means the address was cleared afterwards.
      outcome.message = 'This link needs a passcode, but no email address is set for it. Please contact your sales representative.';
      return outcome;
    }

    Integer sent = link.OTP_Sent_Count__c == null ? 0 : Integer.valueOf(link.OTP_Sent_Count__c);
    if (sent >= MAX_SENDS) {
      outcome.message = 'Too many passcodes have been requested for this link. Please contact your sales representative for a new one.';
      return outcome;
    }

    String code = newPasscode();
    link.OTP_Hash__c = hash(link.Token__c, code);
    link.OTP_Expires_At__c = Datetime.now().addMinutes(CODE_TTL_MINUTES);
    link.OTP_Attempts__c = 0;
    link.OTP_Sent_Count__c = sent + 1;

    Boolean delivered = deliver(link, code);
    if (!delivered) {
      outcome.message = 'We could not send the passcode just now. Please try again, or contact your sales representative.';
      return outcome;
    }

    // Persisted only after a successful send, so a delivery failure does not invalidate a code the customer may already hold.
    update link;

    outcome.sent = true;
    outcome.maskedRecipient = maskEmail(link.Recipient_Email__c);
    outcome.message = 'We sent a 6-digit code to ' + outcome.maskedRecipient + '.';
    return outcome;
  }

  // Checks a submitted code and, on success, mints the session grant that spares the customer a challenge on every page load.
  public static VerifyOutcome verifyPasscode(Showroom_Token__c link, String submitted) {
    VerifyOutcome outcome = new VerifyOutcome();

    if (String.isBlank(link.OTP_Hash__c) || link.OTP_Expires_At__c == null) {
      outcome.message = 'Request a passcode first.';
      return outcome;
    }
    if (link.OTP_Expires_At__c <= Datetime.now()) {
      outcome.message = 'That passcode has expired. Request a new one.';
      return outcome;
    }

    Integer attempts = link.OTP_Attempts__c == null ? 0 : Integer.valueOf(link.OTP_Attempts__c);
    if (attempts >= MAX_ATTEMPTS) {
      outcome.message = 'Too many incorrect attempts. Request a new passcode.';
      return outcome;
    }

    String cleaned = submitted == null ? '' : submitted.trim();
    // Compares hashes, not codes: a timing signal on a SHA-256 digest tells an attacker nothing invertible back into the code.
    Boolean correct = String.isNotBlank(cleaned) && hash(link.Token__c, cleaned) == link.OTP_Hash__c;

    if (!correct) {
      link.OTP_Attempts__c = attempts + 1;
      Integer left = MAX_ATTEMPTS - (attempts + 1);
      if (left <= 0) {
        // Burned outright, rather than leaving a dead counter guarding a live hash.
        link.OTP_Hash__c = null;
        link.OTP_Expires_At__c = null;
        outcome.message = 'Too many incorrect attempts. Request a new passcode.';
      } else {
        outcome.message = 'That code is not correct. ' + left + (left == 1 ? ' attempt left.' : ' attempts left.');
      }
      update link;
      return outcome;
    }

    String grant = newGrant();
    link.OTP_Grant_Hash__c = hash(link.Token__c, grant);
    link.OTP_Grant_Expires_At__c = Datetime.now().addHours(GRANT_TTL_HOURS);
    link.OTP_Hash__c = null;
    link.OTP_Expires_At__c = null;
    link.OTP_Attempts__c = 0;
    update link;

    outcome.verified = true;
    outcome.grant = grant;
    return outcome;
  }

  // Whether a grant presented by the browser still unlocks this link.
  public static Boolean grantIsValid(Showroom_Token__c link, String grant) {
    if (String.isBlank(grant) || String.isBlank(link.OTP_Grant_Hash__c)) {
      return false;
    }
    if (link.OTP_Grant_Expires_At__c == null || link.OTP_Grant_Expires_At__c <= Datetime.now()) {
      return false;
    }
    return hash(link.Token__c, grant) == link.OTP_Grant_Hash__c;
  }

  public static String maskEmail(String email) {
    if (String.isBlank(email) || !email.contains('@')) {
      return 'your email address';
    }
    String localPart = email.substringBefore('@');
    String domain = email.substringAfter('@');
    String domainName = domain.contains('.') ? domain.substringBeforeLast('.') : domain;
    String suffix = domain.contains('.') ? '.' + domain.substringAfterLast('.') : '';
    // The domain is masked too, or a leaked link would reveal which company the quote belongs to.
    return localPart.substring(0, 1) + '•••@' + domainName.substring(0, 1) + '•••' + suffix;
  }

  // Salted with the token, itself 128 bits of secret, so two links never produce the same digest for the same code.
  private static String hash(String tokenValue, String secret) {
    Blob digest = Crypto.generateDigest('SHA-256', Blob.valueOf(tokenValue + ':' + secret));
    return EncodingUtil.convertToHex(digest);
  }

  // Six digits from a cryptographically secure source, for the same reason the link token uses Crypto.generateAesKey.
  private static String newPasscode() {
    Integer value = Math.abs(Math.mod(Crypto.getRandomInteger(), 1000000));
    return String.valueOf(value).leftPad(6, '0');
  }

  private static String newGrant() {
    return EncodingUtil.convertToHex(Crypto.generateAesKey(128));
  }

  // Sends the code, returning false rather than throwing so a delivery failure is something the customer can retry.
  private static Boolean deliver(Showroom_Token__c link, String code) {
    Messaging.SingleEmailMessage mail = new Messaging.SingleEmailMessage();
    mail.setToAddresses(new List<String>{ link.Recipient_Email__c });
    mail.setSubject('Your access code: ' + code);
    mail.setPlainTextBody(
      'Your access code is ' +
        code +
        '\n\nEnter it on the page to view your configured quote. The code expires in ' +
        CODE_TTL_MINUTES +
        ' minutes.\n\nIf you did not request this, you can ignore this message.'
    );

    // IsVerified matters as much as IsAllowAllProfiles.
    List<OrgWideEmailAddress> senders = [SELECT Id FROM OrgWideEmailAddress WHERE IsAllowAllProfiles = TRUE AND IsVerified = TRUE LIMIT 1];
    if (senders.isEmpty()) {
      // Deliberately loud: the send below reports success and then vanishes into a spam filter.
      System.debug(
        LoggingLevel.ERROR,
        'Showroom passcode: no verified all-profiles Org-Wide Email Address. Sending as ' +
          UserInfo.getUserName() +
          ' - delivery is unreliable and will usually be dropped for a guest user.'
      );
    } else {
      mail.setOrgWideEmailAddressId(senders[0].Id);
    }

    try {
      List<Messaging.SendEmailResult> results = Messaging.sendEmail(new List<Messaging.SingleEmailMessage>{ mail }, false);
      return !results.isEmpty() && results[0].isSuccess();
    } catch (Exception e) {
      // Guest-context email is restricted in some orgs; the customer gets a retry prompt and the detail stays in the log.
      System.debug(LoggingLevel.ERROR, 'Showroom passcode delivery failed: ' + e.getMessage());
      return false;
    }
  }
}
