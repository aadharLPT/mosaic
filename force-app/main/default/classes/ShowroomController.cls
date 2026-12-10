// Developed by Aadhar Agarwal
// Guest-facing controller that serves the Virtual Showroom view, the passcode check and the e-signature.

// Without sharing on purpose: a guest has no Quote access, so the token, expiry check and allowlisted ShowroomView gate every read.
public without sharing class ShowroomController {
  @TestVisible
  private static final String STATUS_ACTIVE = 'Active';
  @TestVisible
  private static final String STATUS_SIGNED = 'Signed';

  // One loader for all three entry points.
  private static Showroom_Token__c loadToken(String token) {
    if (String.isBlank(token)) {
      return null;
    }
    List<Showroom_Token__c> tokens = [
      SELECT
        Quote__c,
        Token__c,
        Status__c,
        Expiry__c,
        OTP_Required__c,
        Signed_At__c,
        Signer_Name__c,
        Signed_Configuration_Hash__c,
        Recipient_Email__c,
        Requires_New_Acceptance__c,
        OTP_Hash__c,
        OTP_Expires_At__c,
        OTP_Attempts__c,
        OTP_Sent_Count__c,
        OTP_Grant_Hash__c,
        OTP_Grant_Expires_At__c
      FROM Showroom_Token__c
      WHERE Token__c = :token
      LIMIT 1
    ];
    return tokens.isEmpty() ? null : tokens[0];
  }

  // The link's own validity, independent of any passcode.
  private static String linkUnavailableReason(Showroom_Token__c link) {
    if (link == null) {
      return 'This link is no longer available.';
    }
    if (link.Status__c != STATUS_ACTIVE && link.Status__c != STATUS_SIGNED) {
      return 'This link is no longer available.';
    }
    if (link.Expiry__c == null || link.Expiry__c <= Datetime.now()) {
      return 'This link has expired.';
    }
    return null;
  }

  // The same verdict as a stable code.
  private static String linkUnavailableCode(Showroom_Token__c link) {
    if (link != null && link.Expiry__c != null && link.Expiry__c <= Datetime.now() && (link.Status__c == STATUS_ACTIVE || link.Status__c == STATUS_SIGNED)) {
      return 'EXPIRED';
    }
    return 'EXPIRED_OR_GONE';
  }

  // Fills in whether this quote has been accepted, by whom and when.
  private static void applySignedState(ShowroomView view, Showroom_Token__c link) {
    if (link.Signed_At__c != null) {
      view.alreadySigned = true;
      view.signedAt = link.Signed_At__c;
      view.signerName = link.Signer_Name__c;
      view.signedConfigurationHash = link.Signed_Configuration_Hash__c;
      return;
    }
    // Minted specifically to supersede an earlier acceptance.
    if (link.Requires_New_Acceptance__c == true) {
      return;
    }
    if (link.Quote__c == null) {
      return;
    }
    List<Showroom_Token__c> signed = [
      SELECT Signed_At__c, Signer_Name__c, Signed_Configuration_Hash__c
      FROM Showroom_Token__c
      WHERE Quote__c = :link.Quote__c AND Signed_At__c != NULL
      ORDER BY Signed_At__c DESC
      LIMIT 1
    ];
    if (!signed.isEmpty()) {
      view.alreadySigned = true;
      view.signedAt = signed[0].Signed_At__c;
      view.signerName = signed[0].Signer_Name__c;
      view.signedConfigurationHash = signed[0].Signed_Configuration_Hash__c;
    }
  }

  // Flags a quote that has been changed since the customer accepted it.
  private static void applyConfigurationDrift(ShowroomView view, Id quoteId) {
    if (!view.alreadySigned || String.isBlank(view.signedConfigurationHash)) {
      return;
    }
    String current = ConfigurationSnapshotService.configurationFingerprint(quoteId);
    view.configurationChanged = String.isNotBlank(current) && current != view.signedConfigurationHash;
  }

  public class ShowroomLine {
    @AuraEnabled
    public String name;
    @AuraEnabled
    public Decimal quantity;
    @AuraEnabled
    public Decimal unitPrice;
    @AuraEnabled
    public Decimal lineTotal;
    // True for a bundle's own line, so the page can emphasise it above its components.
    @AuraEnabled
    public Boolean isBundle = false;
  }

  // One configured bundle on the quote.
  public class ConfiguredProduct {
    @AuraEnabled
    public String productName;
    @AuraEnabled
    public String productCode;
    @AuraEnabled
    public String viewerConfigJson;
    @AuraEnabled
    public String configurationPayload;
    // Attribute and option names, for the chip row under this product's model.
    @AuraEnabled
    public List<String> highlights = new List<String>();
  }

  public class ShowroomView {
    @AuraEnabled
    public Boolean valid = false;
    // Why the link did not open, for a friendly page rather than an exception.
    @AuraEnabled
    public String unavailableReason;
    // The same verdict as a stable code - EXPIRED, EXPIRED_OR_GONE or NOT_CONFIGURED - so the page picks its own headline and artwork.
    @AuraEnabled
    public String unavailableCode;

    @AuraEnabled
    public String quoteNumber;
    @AuraEnabled
    public String accountName;
    // Every configured bundle on the quote, in the order their lines appear.
    @AuraEnabled
    public List<ConfiguredProduct> products = new List<ConfiguredProduct>();
    @AuraEnabled
    public List<ShowroomLine> lines = new List<ShowroomLine>();
    @AuraEnabled
    public Decimal grandTotal = 0;
    @AuraEnabled
    public String currencyCode;

    @AuraEnabled
    public Datetime expiresAt;
    @AuraEnabled
    public Boolean otpRequired = false;
    @AuraEnabled
    public Boolean alreadySigned = false;
    // When it was accepted, so a returning customer sees confirmation rather than a live form.
    @AuraEnabled
    public Datetime signedAt;
    @AuraEnabled
    public String signerName;
    // The quote has changed since it was accepted.
    @AuraEnabled
    public Boolean configurationChanged = false;
    // Deliberately not @AuraEnabled: an internal working value derived from prices and product Ids, never sent to the browser.
    public String signedConfigurationHash;

    // The link is good but a passcode is owed - a step the customer can complete, not a dead end.
    @AuraEnabled
    public Boolean otpChallenge = false;
    // Masked destination, so the right person knows which inbox to check.
    @AuraEnabled
    public String otpHint;
  }

  // The customer-facing page load.
  @AuraEnabled(cacheable=true)
  public static ShowroomView getShowroom(String token, String grant) {
    ShowroomView view = new ShowroomView();
    Showroom_Token__c link = loadToken(token);

    String unavailable = linkUnavailableReason(link);
    if (unavailable != null) {
      view.unavailableReason = unavailable;
      view.unavailableCode = linkUnavailableCode(link);
      view.alreadySigned = link != null && link.Signed_At__c != null;
      return view;
    }

    view.expiresAt = link.Expiry__c;
    view.otpRequired = link.OTP_Required__c == true;

    // Signed state is a property of the quote.
    applySignedState(view, link);

    // The gate.
    if (view.otpRequired && !ShowroomOtpService.grantIsValid(link, grant)) {
      view.otpChallenge = true;
      view.otpHint = ShowroomOtpService.maskEmail(link.Recipient_Email__c);
      return view;
    }

    populateConfiguration(view, link.Quote__c);
    // After the configuration is built, so the banner and the lines beneath it describe the same read of the quote.
    applyConfigurationDrift(view, link.Quote__c);
    return view;
  }

  // Mails a fresh passcode to the address the rep fixed on this link.
  @AuraEnabled
  public static ShowroomOtpService.SendOutcome requestPasscode(String token) {
    Showroom_Token__c link = loadToken(token);
    ShowroomOtpService.SendOutcome outcome = new ShowroomOtpService.SendOutcome();

    String unavailable = linkUnavailableReason(link);
    if (unavailable != null) {
      outcome.message = unavailable;
      return outcome;
    }
    if (link.OTP_Required__c != true) {
      outcome.message = 'This link does not need a passcode.';
      return outcome;
    }
    return ShowroomOtpService.sendPasscode(link);
  }

  // Checks a submitted passcode and, on success, returns the grant and the populated view together.
  @AuraEnabled
  public static VerifyResult verifyPasscode(String token, String code) {
    VerifyResult result = new VerifyResult();
    Showroom_Token__c link = loadToken(token);

    String unavailable = linkUnavailableReason(link);
    if (unavailable != null) {
      result.message = unavailable;
      return result;
    }
    if (link.OTP_Required__c != true) {
      result.message = 'This link does not need a passcode.';
      return result;
    }

    ShowroomOtpService.VerifyOutcome outcome = ShowroomOtpService.verifyPasscode(link, code);
    result.verified = outcome.verified;
    result.message = outcome.message;
    if (!outcome.verified) {
      return result;
    }

    result.grant = outcome.grant;
    ShowroomView view = new ShowroomView();
    view.expiresAt = link.Expiry__c;
    view.otpRequired = true;
    // The same helper getShowroom uses.
    applySignedState(view, link);
    populateConfiguration(view, link.Quote__c);
    applyConfigurationDrift(view, link.Quote__c);
    result.view = view;
    return result;
  }

  // Records the customer's acceptance, delegating every record change to ShowroomSignatureService.
  @AuraEnabled
  public static SignatureResult submitSignature(String token, String grant, String signerName, String signerEmail, Boolean agreed, String signatureImage) {
    SignatureResult result = new SignatureResult();
    Showroom_Token__c link = loadToken(token);

    String unavailable = linkUnavailableReason(link);
    if (unavailable != null) {
      result.message = unavailable;
      return result;
    }
    // Checked across the quote, not just this link, or a second link minted after acceptance would let a later signature replace the record of the first.
    ShowroomView signedState = new ShowroomView();
    applySignedState(signedState, link);
    if (signedState.alreadySigned) {
      result.message = 'This quote has already been signed.';
      return result;
    }
    // A protected link must not be signable without the passcode, or the gate protects only reading and acceptance is the more consequential act.
    if (link.OTP_Required__c == true && !ShowroomOtpService.grantIsValid(link, grant)) {
      result.message = 'Please enter the passcode before signing.';
      return result;
    }
    if (String.isBlank(signerName)) {
      result.message = 'Enter your full name.';
      return result;
    }
    if (String.isBlank(signerEmail)) {
      result.message = 'Enter your work email.';
      return result;
    }
    if (agreed != true) {
      result.message = 'Please tick the box to confirm you accept the quote.';
      return result;
    }
    if (String.isBlank(signatureImage)) {
      result.message = 'Please draw your signature.';
      return result;
    }

    ShowroomSignatureService.SignatureRequest request = new ShowroomSignatureService.SignatureRequest();
    request.token = link.Token__c;
    request.signerName = signerName.trim();
    request.signerEmail = signerEmail.trim();
    // The signer's IP is not available to a guest request, so it stays empty by design.
    request.signerIp = null;
    request.signatureImage = signatureImage;

    String refusal;
    try {
      refusal = ShowroomSignatureService.record(request);
    } catch (Exception e) {
      // Logged before being replaced with something readable.
      System.debug(LoggingLevel.ERROR, 'Showroom signature failed: ' + e.getTypeName() + ': ' + e.getMessage() + ' at ' + e.getStackTraceString());
      result.message = 'We could not record your acceptance. Please try again.';
      return result;
    }
    if (refusal != null) {
      result.message = refusal;
      return result;
    }

    result.accepted = true;
    result.message = 'Thank you. Your acceptance has been recorded.';
    return result;
  }

  // The outcome of accepting: whether it was recorded, and what to tell the customer.
  public class SignatureResult {
    @AuraEnabled
    public Boolean accepted = false;
    @AuraEnabled
    public String message;
  }

  // A passcode check's answer: the verdict, the grant to keep, and the page it unlocked.
  public class VerifyResult {
    @AuraEnabled
    public Boolean verified = false;
    @AuraEnabled
    public String message;
    @AuraEnabled
    public String grant;
    @AuraEnabled
    public ShowroomView view;
  }

  // A test seam.
  @TestVisible
  private static List<QuoteLineItem> linesForTest;

  private static List<QuoteLineItem> quoteLines(Id quoteId) {
    if (linesForTest != null) {
      return linesForTest;
    }
    // Filtered on QuoteId alone and sorted out in Apex.
    return [
      SELECT Id, Product2Id, Product2.Name, Quantity, UnitPrice, TotalPrice, ParentQuoteLineItemId, Configuration_Payload__c
      FROM QuoteLineItem
      WHERE QuoteId = :quoteId
    ];
  }

  // Builds the allowlisted projection.
  private static void populateConfiguration(ShowroomView view, Id quoteId) {
    List<Quote> quotes = [SELECT Id, QuoteNumber, Account.Name FROM Quote WHERE Id = :quoteId LIMIT 1];
    if (quotes.isEmpty()) {
      view.unavailableReason = 'This link is no longer available.';
      view.unavailableCode = 'EXPIRED_OR_GONE';
      return;
    }
    // The quote number is a reference the customer can quote back at the rep.
    view.quoteNumber = quotes[0].QuoteNumber;
    view.accountName = quotes[0].Account == null ? null : quotes[0].Account.Name;

    List<QuoteLineItem> allLines = quoteLines(quoteId);

    // Configured lines are identified structurally - a top-level line other lines hang off - not by Configuration_Payload__c.
    Set<Id> parentIds = new Set<Id>();
    for (QuoteLineItem line : allLines) {
      if (line.ParentQuoteLineItemId != null) {
        parentIds.add(line.ParentQuoteLineItemId);
      }
    }
    // Every configured bundle, not just the first.
    List<QuoteLineItem> roots = new List<QuoteLineItem>();
    for (QuoteLineItem line : allLines) {
      if (line.ParentQuoteLineItemId == null && parentIds.contains(line.Id)) {
        roots.add(line);
      }
    }
    if (roots.isEmpty()) {
      // Not the same class of problem as a dead link and must not read like one.
      view.unavailableReason = 'This quote has no configured product to display yet.';
      view.unavailableCode = 'NOT_CONFIGURED';
      return;
    }

    view.currencyCode = UserInfo.getDefaultCurrency();

    // Cached per product so several bundles of the same product stay within SOQL limits.
    Map<Id, String> viewerConfigByProduct = new Map<Id, String>();
    Map<Id, String> productCodeByProduct = new Map<Id, String>();

    for (QuoteLineItem root : roots) {
      if (!viewerConfigByProduct.containsKey(root.Product2Id)) {
        viewerConfigByProduct.put(root.Product2Id, ProductConfigProvider.getViewerConfigForProduct(root.Product2Id));
        productCodeByProduct.put(root.Product2Id, productCodeFor(root.Product2Id));
      }

      ConfiguredProduct product = new ConfiguredProduct();
      product.productName = root.Product2 == null ? null : root.Product2.Name;
      // Derived live per line, not read from Configuration_Payload__c.
      product.configurationPayload = ConfigurationSnapshotService.currentPayload(root.Id);
      product.viewerConfigJson = viewerConfigByProduct.get(root.Product2Id);
      product.productCode = productCodeByProduct.get(root.Product2Id);
      product.highlights = highlightsFrom(product.configurationPayload);
      view.products.add(product);

      // Each bundle line, then its own components beneath it.
      ShowroomLine bundleLine = toLine(root);
      bundleLine.isBundle = true;
      view.lines.add(bundleLine);
      for (QuoteLineItem line : allLines) {
        if (line.ParentQuoteLineItemId == root.Id) {
          view.lines.add(toLine(line));
        }
      }
    }

    for (ShowroomLine line : view.lines) {
      view.grandTotal += line.lineTotal == null ? 0 : line.lineTotal;
    }
    view.valid = true;
  }

  private static String productCodeFor(Id productId) {
    List<Product2> products = [SELECT ProductCode FROM Product2 WHERE Id = :productId LIMIT 1];
    return products.isEmpty() ? null : products[0].ProductCode;
  }

  // Chip labels for the row under the model: each attribute's chosen value, then each component's name.
  private static List<String> highlightsFrom(String payloadJson) {
    List<String> labels = new List<String>();
    if (String.isBlank(payloadJson)) {
      return labels;
    }
    Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(payloadJson);
    for (Object entry : (List<Object>) payload.get('attributes')) {
      Object value = ((Map<String, Object>) entry).get('value');
      String text = value == null ? '' : String.valueOf(value);
      // Checkbox attributes serialize as "true"/"false", and neither makes a meaningful chip on its own.
      if (String.isNotBlank(text) && text != 'true' && text != 'false') {
        labels.add(text);
      }
    }
    for (Object entry : (List<Object>) payload.get('components')) {
      Object name = ((Map<String, Object>) entry).get('productName');
      if (name != null && String.isNotBlank(String.valueOf(name))) {
        labels.add(String.valueOf(name));
      }
    }
    return labels;
  }

  private static ShowroomLine toLine(QuoteLineItem source) {
    ShowroomLine line = new ShowroomLine();
    line.name = source.Product2 == null ? null : source.Product2.Name;
    line.quantity = source.Quantity;
    line.unitPrice = source.UnitPrice;
    line.lineTotal = source.TotalPrice;
    return line;
  }
}
