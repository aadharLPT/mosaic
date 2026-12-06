// Developed by Aadhar Agarwal
// Supplies the configured build, line table and signature data to the Document Builder quote template.

public with sharing class QuoteDocumentController {
  // A drawing plus its configuration, for one configured bundle line on the quote.
  public class ConfiguredBuild {
    @AuraEnabled
    public String productName;
    @AuraEnabled
    public String productCode;
    @AuraEnabled
    public String caption;
    @AuraEnabled
    public String imageUrl;
    @AuraEnabled
    public Boolean hasImage = false;
    // The base product then each included component, in one list, so an attribute value sits beside the part it describes.
    @AuraEnabled
    public List<ConfiguredItem> items = new List<ConfiguredItem>();
  }

  // One row of the configuration table: a part, plus whichever attribute values describe that part.
  public class ConfiguredItem {
    @AuraEnabled
    public String name;
    @AuraEnabled
    public String code;
    @AuraEnabled
    public Boolean isBase = false;
    @AuraEnabled
    public List<DetailRow> details = new List<DetailRow>();
  }

  public class DetailRow {
    @AuraEnabled
    public String label;
    @AuraEnabled
    public String value;

    private DetailRow(String label, String value) {
      this.label = label;
      this.value = value;
    }
  }

  // A family's styling wiring, read once per family and reused across every bundle of that family on the quote.
  private class FamilyStyling {
    // "<Attribute_Code__c>|<Attribute_Value__c>" to every Target__c a Style Rule for that value declares.
    Map<String, Set<String>> targetsByCodeValue = new Map<String, Set<String>>();
    // Component group name to every Option_Code__c in it.
    Map<String, Set<String>> optionCodesByStepKey = new Map<String, Set<String>>();
  }

  // Every configured bundle on the quote, in a stable order.
  // A test seam.
  @TestVisible
  private static List<QuoteLineItem> linesForTest;

  private static List<QuoteLineItem> configuredLines(Id quoteId) {
    if (linesForTest != null) {
      return linesForTest;
    }
    // Filtered on QuoteId alone and sorted out in Apex.
    return [
      SELECT Id, Product2Id, Product2.Name, Product2.ProductCode, Quantity, ParentQuoteLineItemId, Configuration_Snapshot_Id__c
      FROM QuoteLineItem
      WHERE QuoteId = :quoteId
    ];
  }

  @AuraEnabled(cacheable=true)
  public static List<ConfiguredBuild> getConfiguredBuilds(Id quoteId) {
    List<ConfiguredBuild> builds = new List<ConfiguredBuild>();
    if (quoteId == null) {
      return builds;
    }

    List<QuoteLineItem> allLines = configuredLines(quoteId);

    // A configured bundle is identified structurally - a top-level line other lines hang off - not by a snapshot field.
    Set<Id> parentIds = new Set<Id>();
    for (QuoteLineItem line : allLines) {
      if (line.ParentQuoteLineItemId != null) {
        parentIds.add(line.ParentQuoteLineItemId);
      }
    }
    List<QuoteLineItem> roots = new List<QuoteLineItem>();
    for (QuoteLineItem line : allLines) {
      if (line.ParentQuoteLineItemId == null && parentIds.contains(line.Id)) {
        roots.add(line);
      }
    }
    if (roots.isEmpty()) {
      return builds;
    }

    Map<Id, Id> latestVersionByDocument = latestVersions(roots);
    // Both cached per request, since the ordinary multi-bundle case is the same product configured twice.
    Map<String, String> familyByProductCode = new Map<String, String>();
    Map<String, FamilyStyling> stylingByFamily = new Map<String, FamilyStyling>();

    for (QuoteLineItem root : roots) {
      ConfiguredBuild build = new ConfiguredBuild();
      build.productName = root.Product2 == null ? null : root.Product2.Name;
      build.productCode = root.Product2 == null ? null : root.Product2.ProductCode;

      Id versionId = root.Configuration_Snapshot_Id__c == null ? null : latestVersionByDocument.get((Id) root.Configuration_Snapshot_Id__c);
      if (versionId != null) {
        // Re-read every time: the document Id is stable across re-saves but the version Id is not, and a cached version prints an old drawing.
        build.imageUrl = '/sfc/servlet.shepherd/version/download/' + versionId;
        build.hasImage = true;
      }

      if (String.isNotBlank(build.productCode) && !familyByProductCode.containsKey(build.productCode)) {
        familyByProductCode.put(build.productCode, resolveProductFamily(build.productCode));
      }
      String family = familyByProductCode.get(build.productCode);
      if (family != null && !stylingByFamily.containsKey(family)) {
        stylingByFamily.put(family, queryFamilyStyling(family));
      }
      FamilyStyling styling = family == null ? new FamilyStyling() : stylingByFamily.get(family);

      // Derived live rather than read from Configuration_Payload__c.
      populateItems(build, ConfigurationSnapshotService.currentPayload(root.Id), styling);
      builds.add(build);
    }

    applyCaptions(builds);
    return builds;
  }

  // Resolves a family from a product code, using the same join as ProductConfigProvider.
  private static String resolveProductFamily(String productCode) {
    List<Configurator_Asset__mdt> frames = [SELECT Product_Family__c FROM Configurator_Asset__mdt WHERE Option_Code__c = :productCode AND Is_Frame__c = TRUE LIMIT 1];
    return frames.isEmpty() ? null : frames[0].Product_Family__c;
  }

  // Reads the same metadata the 3D viewer renders from.
  private static FamilyStyling queryFamilyStyling(String family) {
    FamilyStyling styling = new FamilyStyling();
    for (Configurator_Asset__mdt record : [
      SELECT Record_Type__c, Attribute_Code__c, Attribute_Value__c, Target__c, Option_Code__c, Step_Key__c
      FROM Configurator_Asset__mdt
      WHERE Product_Family__c = :family
    ]) {
      if (record.Record_Type__c == 'Style Rule') {
        if (String.isBlank(record.Target__c)) {
          continue;
        }
        String key = record.Attribute_Code__c + '|' + record.Attribute_Value__c;
        Set<String> targets = styling.targetsByCodeValue.get(key);
        if (targets == null) {
          targets = new Set<String>();
          styling.targetsByCodeValue.put(key, targets);
        }
        targets.add(record.Target__c);
      } else if (String.isNotBlank(record.Step_Key__c) && String.isNotBlank(record.Option_Code__c)) {
        Set<String> optionCodes = styling.optionCodesByStepKey.get(record.Step_Key__c);
        if (optionCodes == null) {
          optionCodes = new Set<String>();
          styling.optionCodesByStepKey.put(record.Step_Key__c, optionCodes);
        }
        optionCodes.add(record.Option_Code__c);
      }
    }
    return styling;
  }

  private static Map<Id, Id> latestVersions(List<QuoteLineItem> roots) {
    Set<Id> documentIds = new Set<Id>();
    for (QuoteLineItem root : roots) {
      if (root.Configuration_Snapshot_Id__c != null) {
        documentIds.add((Id) root.Configuration_Snapshot_Id__c);
      }
    }
    Map<Id, Id> latest = new Map<Id, Id>();
    for (ContentDocument document : [SELECT Id, LatestPublishedVersionId FROM ContentDocument WHERE Id IN :documentIds]) {
      latest.put(document.Id, document.LatestPublishedVersionId);
    }
    return latest;
  }

  // Builds the base-product row and one row per included component, then pairs each configured attribute onto the part it belongs to.
  private static void populateItems(ConfiguredBuild build, String payloadJson, FamilyStyling styling) {
    if (String.isBlank(payloadJson)) {
      return;
    }
    Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(payloadJson);

    ConfiguredItem baseItem = new ConfiguredItem();
    baseItem.name = build.productName;
    baseItem.code = build.productCode;
    baseItem.isBase = true;
    build.items.add(baseItem);

    // Keyed by option code so a Style Rule target resolves back to a row.
    Map<String, ConfiguredItem> itemByCode = new Map<String, ConfiguredItem>();
    if (String.isNotBlank(build.productCode)) {
      itemByCode.put(build.productCode, baseItem);
    }

    // Keyed by the quote line each row came from, which is the authoritative owner of an attribute value.
    Map<String, ConfiguredItem> itemByLineId = new Map<String, ConfiguredItem>();
    String rootLineId = text(payload.get('quoteLineId'));
    if (String.isNotBlank(rootLineId)) {
      itemByLineId.put(rootLineId, baseItem);
    }

    for (Object entry : (List<Object>) payload.get('components')) {
      Map<String, Object> component = (Map<String, Object>) entry;
      String label = text(component.get('productName'));
      if (String.isBlank(label)) {
        continue;
      }
      ConfiguredItem item = new ConfiguredItem();
      item.name = label;
      item.code = text(component.get('productCode'));
      build.items.add(item);
      if (String.isNotBlank(item.code)) {
        itemByCode.put(item.code, item);
      }
      String lineId = text(component.get('quoteLineId'));
      if (String.isNotBlank(lineId)) {
        itemByLineId.put(lineId, item);
      }
    }

    for (Object entry : (List<Object>) payload.get('attributes')) {
      Map<String, Object> attribute = (Map<String, Object>) entry;
      String code = text(attribute.get('code'));
      String label = text(attribute.get('name'));
      String rawValue = text(attribute.get('value'));
      if (String.isBlank(label) || String.isBlank(rawValue)) {
        continue;
      }
      // Checkbox attributes serialize as "true"/"false", which read as a bug when printed raw.
      String displayValue = rawValue;
      if (displayValue == 'true' || displayValue == 'false') {
        displayValue = displayValue == 'true' ? 'Yes' : 'No';
      }

      ConfiguredItem owner = itemByLineId.get(text(attribute.get('quoteLineId')));
      if (owner != null) {
        owner.details.add(new DetailRow(label, displayValue));
        continue;
      }

      Set<String> resolvedCodes = resolveTargets(styling.targetsByCodeValue.get(code + '|' + rawValue), styling.optionCodesByStepKey, itemByCode, build.productCode);
      for (String itemCode : resolvedCodes) {
        ConfiguredItem item = itemByCode.get(itemCode);
        if (item != null) {
          item.details.add(new DetailRow(label, displayValue));
        }
      }
    }
  }

  // Expands a Style Rule's targets ('frame', an option code, or a group name) into option codes present on this build, falling back to the base product.
  private static Set<String> resolveTargets(Set<String> rawTargets, Map<String, Set<String>> optionCodesByStepKey, Map<String, ConfiguredItem> itemByCode, String baseProductCode) {
    Set<String> resolved = new Set<String>();
    if (rawTargets != null) {
      for (String target : rawTargets) {
        if (target == 'frame') {
          resolved.add(baseProductCode);
        } else if (itemByCode.containsKey(target)) {
          resolved.add(target);
        } else if (optionCodesByStepKey.containsKey(target)) {
          for (String optionCode : optionCodesByStepKey.get(target)) {
            if (itemByCode.containsKey(optionCode)) {
              resolved.add(optionCode);
            }
          }
        }
      }
    }
    if (resolved.isEmpty()) {
      resolved.add(baseProductCode);
    }
    return resolved;
  }

  // Captions only where a product name actually repeats, matching the rule the quote PDF's rich-text field uses so the two agree.
  private static void applyCaptions(List<ConfiguredBuild> builds) {
    Map<String, Integer> totalPerName = new Map<String, Integer>();
    for (ConfiguredBuild build : builds) {
      String name = build.productName == null ? '' : build.productName;
      totalPerName.put(name, (totalPerName.get(name) == null ? 0 : totalPerName.get(name)) + 1);
    }
    Map<String, Integer> seenPerName = new Map<String, Integer>();
    for (ConfiguredBuild build : builds) {
      String name = build.productName == null ? '' : build.productName;
      Integer total = totalPerName.get(name);
      if (total == null || total < 2) {
        continue;
      }
      Integer n = (seenPerName.get(name) == null ? 0 : seenPerName.get(name)) + 1;
      seenPerName.put(name, n);
      build.caption = n + ' of ' + total;
    }
  }

  private static String text(Object value) {
    return value == null ? '' : String.valueOf(value);
  }

  public class LineRow {
    @AuraEnabled
    public String productName;
    @AuraEnabled
    public String productCode;
    @AuraEnabled
    public Decimal quantity;
    @AuraEnabled
    public Decimal listPrice;
    @AuraEnabled
    public Decimal unitPrice;
    @AuraEnabled
    public Decimal discountPercent;
    @AuraEnabled
    public Decimal lineTotal;
    @AuraEnabled
    public Boolean isComponent = false;
  }

  public class QuoteSummary {
    @AuraEnabled
    public String currencyCode;
    @AuraEnabled
    public List<LineRow> lines = new List<LineRow>();
    @AuraEnabled
    public Decimal subtotal;
    @AuraEnabled
    public Decimal discountAmount;
    @AuraEnabled
    public Decimal tax;
    @AuraEnabled
    public Decimal shipping;
    @AuraEnabled
    public Decimal grandTotal;
    // Columns and rows with no value are dropped rather than printed empty.
    @AuraEnabled
    public Boolean showDiscountColumn = false;
    @AuraEnabled
    public Boolean showDiscountRow = false;
    @AuraEnabled
    public Boolean showTax = false;
    @AuraEnabled
    public Boolean showShipping = false;
  }

  // The quote's lines and totals, shaped for print.
  @AuraEnabled(cacheable=true)
  public static QuoteSummary getQuoteSummary(Id quoteId) {
    QuoteSummary summary = new QuoteSummary();
    if (quoteId == null) {
      return summary;
    }
    summary.currencyCode = UserInfo.getDefaultCurrency();

    List<Quote> quotes = [SELECT Id, Subtotal, TotalPrice, Tax, ShippingHandling, GrandTotal FROM Quote WHERE Id = :quoteId LIMIT 1];
    if (quotes.isEmpty()) {
      return summary;
    }
    Quote quote = quotes[0];
    summary.subtotal = quote.Subtotal;
    // Derived rather than read from Quote.AppliedDiscountAmount.
    summary.discountAmount = quote.Subtotal != null && quote.TotalPrice != null && quote.Subtotal > quote.TotalPrice ? quote.Subtotal - quote.TotalPrice : null;
    summary.tax = quote.Tax;
    summary.shipping = quote.ShippingHandling;
    summary.grandTotal = quote.GrandTotal == null ? quote.TotalPrice : quote.GrandTotal;
    summary.showDiscountRow = isPositive(summary.discountAmount);
    summary.showTax = isPositive(quote.Tax);
    summary.showShipping = isPositive(quote.ShippingHandling);

    List<QuoteLineItem> allLines = [
      SELECT Id, Product2Id, Product2.Name, Product2.ProductCode, Quantity, ListPrice, UnitPrice, Discount, TotalPrice, ParentQuoteLineItemId, SortOrder
      FROM QuoteLineItem
      WHERE QuoteId = :quoteId
      ORDER BY SortOrder NULLS LAST
    ];

    // Components are nested beneath their own parent.
    Map<Id, List<QuoteLineItem>> childrenByParent = new Map<Id, List<QuoteLineItem>>();
    for (QuoteLineItem line : allLines) {
      if (line.ParentQuoteLineItemId == null) {
        continue;
      }
      if (!childrenByParent.containsKey(line.ParentQuoteLineItemId)) {
        childrenByParent.put(line.ParentQuoteLineItemId, new List<QuoteLineItem>());
      }
      childrenByParent.get(line.ParentQuoteLineItemId).add(line);
    }

    for (QuoteLineItem line : allLines) {
      if (line.ParentQuoteLineItemId != null) {
        continue;
      }
      summary.lines.add(toRow(line, false));
      for (QuoteLineItem child : childrenByParent.get(line.Id) == null ? new List<QuoteLineItem>() : childrenByParent.get(line.Id)) {
        summary.lines.add(toRow(child, true));
      }
    }

    for (LineRow row : summary.lines) {
      if (isPositive(row.discountPercent)) {
        summary.showDiscountColumn = true;
        break;
      }
    }
    return summary;
  }

  private static LineRow toRow(QuoteLineItem line, Boolean isComponent) {
    LineRow row = new LineRow();
    row.productName = line.Product2 == null ? null : line.Product2.Name;
    row.productCode = line.Product2 == null ? null : line.Product2.ProductCode;
    row.quantity = line.Quantity;
    row.listPrice = line.ListPrice;
    row.unitPrice = line.UnitPrice;
    row.discountPercent = line.Discount;
    row.lineTotal = line.TotalPrice;
    row.isComponent = isComponent;
    return row;
  }

  private static Boolean isPositive(Decimal value) {
    return value != null && value != 0;
  }

  public class SignatureBlock {
    @AuraEnabled
    public Boolean signed = false;
    @AuraEnabled
    public String signerName;
    @AuraEnabled
    public String signerEmail;
    @AuraEnabled
    public String signedAt;
    @AuraEnabled
    public String signatureImageUrl;
    @AuraEnabled
    public Boolean hasSignatureImage = false;
  }

  // The acceptance block: the customer's captured signature when the quote was signed in the Virtual Showroom, otherwise blank signing lines.
  @AuraEnabled(cacheable=true)
  public static SignatureBlock getSignature(Id quoteId) {
    SignatureBlock block = new SignatureBlock();
    if (quoteId == null) {
      return block;
    }
    // Signed-ness belongs to the quote.
    List<Showroom_Token__c> signedTokens = [
      SELECT Id, Signer_Name__c, Signer_Email__c, Signed_At__c, Signature_Image__c
      FROM Showroom_Token__c
      WHERE Quote__c = :quoteId AND Status__c = 'Signed'
      ORDER BY Signed_At__c DESC
      LIMIT 1
    ];
    if (signedTokens.isEmpty()) {
      return block;
    }
    Showroom_Token__c token = signedTokens[0];
    block.signed = true;
    block.signerName = token.Signer_Name__c;
    block.signerEmail = token.Signer_Email__c;
    block.signedAt = token.Signed_At__c == null ? null : token.Signed_At__c.format('d MMMM yyyy');

    // The file filed on the quote is preferred over the base64 field.
    Id versionId = signatureVersionId(quoteId);
    if (versionId != null) {
      block.signatureImageUrl = '/sfc/servlet.shepherd/version/download/' + versionId;
      block.hasSignatureImage = true;
    } else if (String.isNotBlank(token.Signature_Image__c)) {
      String stored = token.Signature_Image__c;
      block.signatureImageUrl = stored.startsWith('data:') ? stored : 'data:image/png;base64,' + stored;
      block.hasSignatureImage = true;
    }
    return block;
  }

  private static Id signatureVersionId(Id quoteId) {
    String expectedTitle = 'Signature-' + quoteId;
    // ContentDocumentLink must be filtered by a single LinkedEntityId, or the query fails as an implementation restriction.
    for (ContentDocumentLink link : [
      SELECT ContentDocumentId, ContentDocument.Title, ContentDocument.LatestPublishedVersionId
      FROM ContentDocumentLink
      WHERE LinkedEntityId = :quoteId
    ]) {
      if (link.ContentDocument != null && link.ContentDocument.Title != null && link.ContentDocument.Title.startsWith(expectedTitle)) {
        return link.ContentDocument.LatestPublishedVersionId;
      }
    }
    return null;
  }
}
