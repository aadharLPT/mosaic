// Developed by Aadhar Agarwal
// Records a customer's Virtual Showroom acceptance against the quote.

// Without sharing on purpose: runs for the site guest and writes only the token, its quote's status and the signature.
public without sharing class ShowroomSignatureService {
  private static final String STATUS_ACTIVE = 'Active';
  private static final String STATUS_SIGNED = 'Signed';

  // What the customer submitted; a claim in every field.
  public class SignatureRequest {
    public String token;
    public String signerName;
    public String signerEmail;
    public String signerIp;
    public String signatureImage;
  }

  // Records the acceptance.
  public static String record(SignatureRequest request) {
    if (request == null || String.isBlank(request.token)) {
      return 'This link is no longer available.';
    }

    List<Showroom_Token__c> tokens = [SELECT Id, Token__c, Quote__c, Status__c, Expiry__c, Signed_At__c FROM Showroom_Token__c WHERE Token__c = :request.token LIMIT 1];
    if (tokens.isEmpty()) {
      return 'This link is no longer available.';
    }
    Showroom_Token__c link = tokens[0];

    // Re-validated against the database.
    if (link.Status__c != STATUS_ACTIVE) {
      return link.Status__c == STATUS_SIGNED ? 'This quote has already been signed.' : 'This link is no longer available.';
    }
    if (link.Expiry__c == null || link.Expiry__c <= Datetime.now()) {
      return 'This link has expired.';
    }
    if (link.Signed_At__c != null) {
      return 'This quote has already been signed.';
    }

    link.Status__c = STATUS_SIGNED;
    link.Signed_At__c = Datetime.now();
    link.Signer_Name__c = truncate(request.signerName, 120);
    link.Signer_Email__c = request.signerEmail;
    link.Signer_IP__c = truncate(request.signerIp, 45);
    // The durable copy.
    link.Signature_Image__c = request.signatureImage;
    // What they agreed to, fingerprinted in the same transaction as the signature.
    link.Signed_Configuration_Hash__c = ConfigurationSnapshotService.configurationFingerprint(link.Quote__c);
    // A signed link needs no passcode session, and a grant left behind would outlive what it was issued against.
    link.OTP_Hash__c = null;
    link.OTP_Expires_At__c = null;
    link.OTP_Grant_Hash__c = null;
    link.OTP_Grant_Expires_At__c = null;
    update link;

    // The quote comes from the token, never from the caller.
    if (link.Quote__c != null) {
      // Allowed to fail without losing the signature.
      logFailures('Quote', Database.update(new Quote(Id = link.Quote__c, Status = 'Accepted'), false));
      // No file is created here: a guest can insert a ContentVersion but not the ContentDocumentLink that puts it on the Quote.
    }
    return null;
  }

  // Puts a signed token's signature onto its Quote as a file.
  public static void fileSignatureOnQuote(Id tokenId) {
    List<Showroom_Token__c> tokens = [SELECT Id, Quote__c, Signature_Image__c, Signed_At__c FROM Showroom_Token__c WHERE Id = :tokenId LIMIT 1];
    if (tokens.isEmpty()) {
      return;
    }
    Showroom_Token__c link = tokens[0];
    if (link.Signed_At__c == null || link.Quote__c == null || String.isBlank(link.Signature_Image__c)) {
      return;
    }

    // ContentDocumentLink must be filtered by a single LinkedEntityId.
    Set<Id> documentIds = new Set<Id>();
    for (ContentDocumentLink existing : [SELECT ContentDocumentId FROM ContentDocumentLink WHERE LinkedEntityId = :link.Quote__c]) {
      documentIds.add(existing.ContentDocumentId);
    }
    String title = 'Signature-' + link.Quote__c;
    if (!documentIds.isEmpty()) {
      List<ContentDocument> already = [SELECT Id FROM ContentDocument WHERE Id IN :documentIds AND Title = :title];
      if (!already.isEmpty()) {
        return;
      }
    }
    storeSignature(link.Quote__c, link.Signature_Image__c);
  }

  private static void logFailures(String label, Database.SaveResult result) {
    if (result.isSuccess()) {
      return;
    }
    for (Database.Error error : result.getErrors()) {
      System.debug(LoggingLevel.ERROR, 'Showroom signature: ' + label + ' write failed - ' + error.getStatusCode() + ': ' + error.getMessage() + ' ' + error.getFields());
    }
  }

  // Files the drawn signature against the Quote, where anyone reviewing the deal will find it.
  private static void storeSignature(Id quoteId, String signatureImage) {
    String base64 = stripDataUrl(signatureImage);
    if (String.isBlank(base64)) {
      return;
    }
    ContentVersion version = new ContentVersion(
      Title = 'Signature-' + quoteId,
      PathOnClient = 'Signature-' + quoteId + '.png',
      VersionData = EncodingUtil.base64Decode(base64),
      Origin = 'H'
    );
    insert version;

    // ContentDocumentId only exists once the version is saved.
    ContentVersion saved = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :version.Id LIMIT 1];
    // Logged rather than swallowed: a discarded failure here is what once hid a file being attached to nothing.
    logFailures('ContentDocumentLink', Database.insert(new ContentDocumentLink(ContentDocumentId = saved.ContentDocumentId, LinkedEntityId = quoteId, ShareType = 'V'), false));
  }

  // Accepts both a raw base64 string and a full `data:image/png;base64,...` URL.
  private static String stripDataUrl(String value) {
    if (String.isBlank(value)) {
      return null;
    }
    Integer marker = value.indexOf('base64,');
    return marker < 0 ? value : value.substring(marker + 7);
  }

  private static String truncate(String value, Integer max) {
    if (String.isBlank(value)) {
      return null;
    }
    return value.length() > max ? value.substring(0, max) : value;
  }
}
