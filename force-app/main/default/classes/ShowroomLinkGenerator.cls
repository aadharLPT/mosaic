// Developed by Aadhar Agarwal
// Creates, lists, revokes and deletes Virtual Showroom links for a quote.

public with sharing class ShowroomLinkGenerator {
  private static final Integer DEFAULT_EXPIRY_DAYS = 30;
  private static final String SHOWROOM_PATH = '/showroom';
  private static final String STATUS_ACTIVE = 'Active';

  public class Request {
    @InvocableVariable(label='Quote Id' required=true)
    public Id quoteId;

    @InvocableVariable(label='Require One-Time Passcode')
    public Boolean otpRequired;

    @InvocableVariable(label='Passcode Recipient Email' description='Where the passcode is sent. Falls back to the quote contact when left blank.')
    public String recipientEmail;

    @InvocableVariable(label='Expires In (Days)')
    public Integer expiryDays;

    // Ask the customer to accept again, superseding an earlier signature.
    @InvocableVariable(label='Requires New Acceptance')
    public Boolean requiresNewAcceptance;
  }

  public class Result {
    @InvocableVariable(label='Virtual Showroom URL')
    @AuraEnabled
    public String url;

    @InvocableVariable(label='Token')
    @AuraEnabled
    public String token;

    @InvocableVariable(label='Expires At')
    @AuraEnabled
    public Datetime expiresAt;

    @InvocableVariable(label='Passcode Required')
    @AuraEnabled
    public Boolean otpRequired = false;

    // The passcode destination in full.
    @InvocableVariable(label='Passcode Recipient')
    @AuraEnabled
    public String recipientEmail;

    // The token record, so the rep-facing list can revoke this exact link.
    @AuraEnabled
    public String recordId;
  }

  // One row of the quote's link list, for the revoke UI.
  public class LinkSummary {
    @AuraEnabled
    public String recordId;
    @AuraEnabled
    public String name;
    @AuraEnabled
    public String status;
    @AuraEnabled
    public Datetime createdDate;
    @AuraEnabled
    public Datetime expiresAt;
    @AuraEnabled
    public Boolean otpRequired = false;
    // In full, for the same reason as Result.recipientEmail.
    @AuraEnabled
    public String recipientEmail;
    // Active and unexpired - the only state in which the link actually opens anything.
    @AuraEnabled
    public Boolean isLive = false;
    // The quote has changed since this link was signed.
    @AuraEnabled
    public Boolean configurationChanged = false;

    @AuraEnabled
    public Datetime signedAt;
    @AuraEnabled
    public String signerName;
    @AuraEnabled
    public String signerEmail;
    // The signature itself, as a data URL the panel can render directly.
    @AuraEnabled
    public String signatureImage;
  }

  // The LWC entry point for the Quote quick action.
  @AuraEnabled
  public static Result generateLink(Id quoteId, Boolean otpRequired, String recipientEmail, Boolean forceNew, Boolean requireNewAcceptance) {
    // A re-acceptance link is by definition a new one.
    if (requireNewAcceptance == true) {
      return newAcceptanceLink(quoteId, otpRequired, recipientEmail);
    }
    if (forceNew != true) {
      // Reuse only a link that already enforces what was asked for.
      Result existing = activeLinkFor(quoteId, otpRequired == true, recipientEmail);
      if (existing != null) {
        return existing;
      }
    }
    Request request = new Request();
    request.quoteId = quoteId;
    request.otpRequired = otpRequired;
    request.recipientEmail = recipientEmail;
    return generate(new List<Request>{ request })[0];
  }

  // Mints a link that asks the customer to accept again, for a quote they have already signed.
  private static Result newAcceptanceLink(Id quoteId, Boolean otpRequired, String recipientEmail) {
    Request request = new Request();
    request.quoteId = quoteId;
    request.otpRequired = otpRequired;
    request.recipientEmail = recipientEmail;
    request.requiresNewAcceptance = true;
    Result result = generate(new List<Request>{ request })[0];

    // Only when there is actually an acceptance to supersede.
    List<Showroom_Token__c> signed = [SELECT Id FROM Showroom_Token__c WHERE Quote__c = :quoteId AND Signed_At__c != NULL LIMIT 1];
    if (!signed.isEmpty()) {
      logFailures(Database.update(new Quote(Id = quoteId, Status = 'Presented'), false));
    }
    return result;
  }

  private static void logFailures(Database.SaveResult result) {
    if (result.isSuccess()) {
      return;
    }
    for (Database.Error error : result.getErrors()) {
      System.debug(LoggingLevel.ERROR, 'Showroom: could not return the quote to Presented - ' + error.getStatusCode() + ': ' + error.getMessage());
    }
  }

  // The quote's current live link, or null, without minting one.
  @AuraEnabled
  public static Result getExistingLink(Id quoteId) {
    return activeLinkFor(quoteId, null, null);
  }

  // The quote's links, newest first, for the rep-facing revoke list.
  @AuraEnabled
  public static List<LinkSummary> listLinks(Id quoteId) {
    Datetime nowValue = Datetime.now();
    List<LinkSummary> summaries = new List<LinkSummary>();
    // Computed once for the whole list rather than per row, since it walks the quote's lines.
    String currentFingerprint = ConfigurationSnapshotService.configurationFingerprint(quoteId);
    for (Showroom_Token__c token : [
      SELECT
        Id,
        Name,
        Status__c,
        CreatedDate,
        Expiry__c,
        OTP_Required__c,
        Recipient_Email__c,
        Signed_At__c,
        Signer_Name__c,
        Signer_Email__c,
        Signature_Image__c,
        Signed_Configuration_Hash__c
      FROM Showroom_Token__c
      WHERE Quote__c = :quoteId
      ORDER BY CreatedDate DESC
      LIMIT 50
    ]) {
      LinkSummary summary = new LinkSummary();
      summary.recordId = token.Id;
      summary.name = token.Name;
      summary.signedAt = token.Signed_At__c;
      summary.signerName = token.Signer_Name__c;
      summary.signerEmail = token.Signer_Email__c;
      summary.signatureImage = token.Signature_Image__c;
      summary.createdDate = token.CreatedDate;
      summary.expiresAt = token.Expiry__c;
      summary.otpRequired = token.OTP_Required__c == true;
      summary.recipientEmail = token.Recipient_Email__c;
      // Only ever true for a signed link that recorded a fingerprint.
      summary.configurationChanged =
        token.Signed_At__c != null &&
        String.isNotBlank(token.Signed_Configuration_Hash__c) &&
        String.isNotBlank(currentFingerprint) &&
        currentFingerprint != token.Signed_Configuration_Hash__c;
      summary.isLive = token.Status__c == STATUS_ACTIVE && token.Expiry__c != null && token.Expiry__c > nowValue;
      // Status__c still reads 'Active' after the expiry date passes.
      summary.status = summary.isLive ? 'Active' : (token.Status__c == STATUS_ACTIVE ? 'Expired' : token.Status__c);
      summaries.add(summary);
    }
    // The token itself is deliberately absent from this list: a list of live tokens on screen is a list of live credentials.
    return summaries;
  }

  // Puts a signed link's signature onto the Quote as a file.
  @AuraEnabled
  public static void fileSignature(Id tokenId) {
    ShowroomSignatureService.fileSignatureOnQuote(tokenId);
  }

  // The kill switch.
  @AuraEnabled
  public static LinkSummary revokeLink(Id tokenId) {
    List<Showroom_Token__c> tokens = [
      SELECT Id, Name, Status__c, CreatedDate, Expiry__c, OTP_Required__c, Recipient_Email__c, Quote__c
      FROM Showroom_Token__c
      WHERE Id = :tokenId
      LIMIT 1
    ];
    if (tokens.isEmpty()) {
      throw new AuraHandledException('That link no longer exists.');
    }
    Showroom_Token__c token = tokens[0];
    if (token.Status__c == 'Signed') {
      // Signed is a terminal record of what the customer accepted, and the link is already closed to further use anyway.
      throw new AuraHandledException('This link has been signed and cannot be revoked.');
    }
    token.Status__c = 'Revoked';
    // Any half-finished passcode session dies with the link, so a grant already in a browser cannot outlive the revocation.
    token.OTP_Hash__c = null;
    token.OTP_Expires_At__c = null;
    token.OTP_Grant_Hash__c = null;
    token.OTP_Grant_Expires_At__c = null;
    update token;

    LinkSummary summary = new LinkSummary();
    summary.recordId = token.Id;
    summary.name = token.Name;
    summary.status = 'Revoked';
    summary.createdDate = token.CreatedDate;
    summary.expiresAt = token.Expiry__c;
    summary.otpRequired = token.OTP_Required__c == true;
    summary.isLive = false;
    return summary;
  }

  // Removes a link that is already dead, to keep the rep's list readable.
  @AuraEnabled
  public static void deleteLink(Id tokenId) {
    List<Showroom_Token__c> tokens = [SELECT Id, Status__c, Expiry__c FROM Showroom_Token__c WHERE Id = :tokenId LIMIT 1];
    if (tokens.isEmpty()) {
      return;
    }
    Showroom_Token__c token = tokens[0];
    if (token.Status__c == 'Signed') {
      throw new AuraHandledException('This link was signed by the customer and is kept as a record of that.');
    }
    Boolean isLive = token.Status__c == STATUS_ACTIVE && token.Expiry__c != null && token.Expiry__c > Datetime.now();
    if (isLive) {
      throw new AuraHandledException('Revoke this link before deleting it.');
    }
    delete token;
  }

  // The quote's newest still-valid link that matches the protection being asked for, or null.
  private static Result activeLinkFor(Id quoteId, Boolean wantsOtp, String wantedRecipient) {
    Datetime nowValue = Datetime.now();
    List<Showroom_Token__c> tokens = [
      SELECT Id, Token__c, Expiry__c, OTP_Required__c, Recipient_Email__c
      FROM Showroom_Token__c
      WHERE Quote__c = :quoteId AND Status__c = :STATUS_ACTIVE AND Expiry__c > :nowValue
      ORDER BY CreatedDate DESC
      LIMIT 1
    ];
    if (tokens.isEmpty()) {
      return null;
    }
    // A null wantsOtp means "whatever this quote already has", for the read-only lookup.
    if (wantsOtp != null && (tokens[0].OTP_Required__c == true) != wantsOtp) {
      return null;
    }
    // A protected link pointed at a different address is a different link, checked only when the rep actually typed one.
    if (wantsOtp == true && String.isNotBlank(wantedRecipient) && !wantedRecipient.trim().equalsIgnoreCase(tokens[0].Recipient_Email__c)) {
      return null;
    }
    Result result = new Result();
    result.recordId = tokens[0].Id;
    result.token = tokens[0].Token__c;
    result.expiresAt = tokens[0].Expiry__c;
    result.otpRequired = tokens[0].OTP_Required__c == true;
    result.recipientEmail = tokens[0].Recipient_Email__c;
    result.url = resolveBaseUrl(Configurator_Admin__c.getInstance()) + SHOWROOM_PATH + '?t=' + tokens[0].Token__c;
    return result;
  }

  @InvocableMethod(label='Generate Virtual Showroom Link' description='Creates an expiring showroom token for a quote and returns the shareable URL.' category='Virtual Showroom')
  public static List<Result> generate(List<Request> requests) {
    List<Showroom_Token__c> tokens = new List<Showroom_Token__c>();
    List<Result> results = new List<Result>();
    Configurator_Admin__c settings = Configurator_Admin__c.getInstance();

    Set<Id> quoteIds = new Set<Id>();
    for (Request request : requests) {
      quoteIds.add(request.quoteId);
    }
    Map<Id, String> quoteEmails = quoteContactEmails(quoteIds);

    for (Request request : requests) {
      Integer days = resolveExpiryDays(request.expiryDays, settings);
      Boolean wantsOtp = request.otpRequired == true;
      String recipient = resolveRecipient(request.recipientEmail, quoteEmails.get(request.quoteId));

      // Refused at mint time, not at open time.
      if (wantsOtp && String.isBlank(recipient)) {
        throw new AuraHandledException('Enter the email address to send the passcode to. This quote has no contact email to fall back on.');
      }

      Showroom_Token__c token = new Showroom_Token__c(
        Token__c = newGuid(),
        Quote__c = request.quoteId,
        Expiry__c = Datetime.now().addDays(days),
        OTP_Required__c = wantsOtp,
        // Stored only when it is actually the passcode destination.
        Recipient_Email__c = wantsOtp ? recipient : null,
        Requires_New_Acceptance__c = request.requiresNewAcceptance == true,
        Status__c = STATUS_ACTIVE
      );
      tokens.add(token);
    }
    insert tokens;

    String baseUrl = resolveBaseUrl(settings);
    for (Showroom_Token__c token : tokens) {
      Result result = new Result();
      result.recordId = token.Id;
      result.token = token.Token__c;
      result.expiresAt = token.Expiry__c;
      result.otpRequired = token.OTP_Required__c;
      result.recipientEmail = token.Recipient_Email__c;
      result.url = baseUrl + SHOWROOM_PATH + '?t=' + token.Token__c;
      results.add(result);
    }
    return results;
  }

  // A rep-typed address wins over the quote's contact.
  private static String resolveRecipient(String requested, String quoteEmail) {
    String candidate = String.isNotBlank(requested) ? requested.trim() : quoteEmail;
    if (String.isBlank(candidate)) {
      return null;
    }
    if (!Pattern.matches('^[^@\\s]+@[^@\\s.]+\\.[^@\\s]+$', candidate)) {
      throw new AuraHandledException('"' + candidate + '" is not a valid email address.');
    }
    return candidate;
  }

  // The quote's own contact email, so a well-populated quote needs no typing at all.
  private static Map<Id, String> quoteContactEmails(Set<Id> quoteIds) {
    Map<Id, String> emails = new Map<Id, String>();
    for (Quote quote : [SELECT Id, Email, Contact.Email FROM Quote WHERE Id IN :quoteIds]) {
      String email = String.isNotBlank(quote.Email) ? quote.Email : (quote.Contact == null ? null : quote.Contact.Email);
      if (String.isNotBlank(email)) {
        emails.put(quote.Id, email);
      }
    }
    return emails;
  }

  private static Integer resolveExpiryDays(Integer requested, Configurator_Admin__c settings) {
    if (requested != null && requested > 0) {
      return requested;
    }
    Decimal configured = settings == null ? null : settings.Showroom_Link_Expiry_Days__c;
    return configured != null && configured > 0 ? Integer.valueOf(configured) : DEFAULT_EXPIRY_DAYS;
  }

  // Falls back to the org's own domain.
  private static String resolveBaseUrl(Configurator_Admin__c settings) {
    String configured = settings == null ? null : settings.Showroom_Base_URL__c;
    if (String.isNotBlank(configured)) {
      return configured.removeEnd('/');
    }
    return URL.getOrgDomainUrl().toExternalForm();
  }

  // RFC-4122-shaped identifier from Crypto.generateAesKey.
  private static String newGuid() {
    String hex = EncodingUtil.convertToHex(Crypto.generateAesKey(128));
    return hex.substring(0, 8) + '-' + hex.substring(8, 12) + '-' + hex.substring(12, 16) + '-' + hex.substring(16, 20) + '-' + hex.substring(20, 32);
  }
}
