// Developed by Aadhar Agarwal
// Saves the 3D snapshot, configured SKU and configuration payload for a configured quote line.

// Inherited sharing so the guest-facing showroom path is not re-scoped by sharing the guest does not have.
public inherited sharing class ConfigurationSnapshotService {
  private static final Integer SKU_MAX_LENGTH = 128;
  private static final Integer PAYLOAD_VERSION = 1;
  private static final String BASE64_MARKER = 'base64,';

  public class ConfigurationResult {
    @AuraEnabled
    public String contentDocumentId;
    @AuraEnabled
    public String configuredSku;
    @AuraEnabled
    public Integer payloadLength;
  }

  private class ConfigurationSummary {
    String sku;
    String payload;
  }

  // Stamps Configured_SKU__c, Configuration_Payload__c and Configuration_Snapshot_Id__c on a saved quote line, storing the supplied PNG as an attached file.
  @AuraEnabled
  public static ConfigurationResult saveConfiguration(Id quoteLineId, String base64Png) {
    if (quoteLineId == null) {
      throw new AuraHandledException('quoteLineId is required.');
    }
    List<QuoteLineItem> roots = [SELECT Id, QuoteId, Product2Id, Quantity, Configuration_Snapshot_Id__c FROM QuoteLineItem WHERE Id = :quoteLineId LIMIT 1];
    if (roots.isEmpty()) {
      throw new AuraHandledException('No quote line found for Id ' + quoteLineId + '.');
    }
    QuoteLineItem root = roots[0];
    ConfigurationSummary summary = describeConfiguration(root);

    ConfigurationResult result = new ConfigurationResult();
    result.configuredSku = summary.sku;
    result.payloadLength = summary.payload.length();
    // Linked to the Quote, not the quote line: ContentDocumentLink rejects a QuoteLineItem Id.
    result.contentDocumentId = String.isBlank(base64Png) ? root.Configuration_Snapshot_Id__c : String.valueOf(saveSnapshot(root.QuoteId, base64Png, snapshotFileName(quoteLineId)));

    root.Configured_SKU__c = summary.sku;
    root.Configuration_Payload__c = summary.payload;
    root.Configuration_Snapshot_Id__c = result.contentDocumentId;
    update root;

    publishDrawingToQuote(root.QuoteId);
    return result;
  }

  // Mirrors the snapshots onto the Quote as rich text.
  private static void publishDrawingToQuote(Id quoteId) {
    if (quoteId == null) {
      return;
    }
    List<QuoteLineItem> lines = [SELECT Id, Product2Id, Configuration_Snapshot_Id__c FROM QuoteLineItem WHERE QuoteId = :quoteId AND Configuration_Snapshot_Id__c != NULL];

    Set<Id> documentIds = new Set<Id>();
    Set<Id> productIds = new Set<Id>();
    for (QuoteLineItem line : lines) {
      documentIds.add((Id) line.Configuration_Snapshot_Id__c);
      if (line.Product2Id != null) {
        productIds.add(line.Product2Id);
      }
    }

    Map<Id, ContentDocument> documents = new Map<Id, ContentDocument>([SELECT Id, LatestPublishedVersionId FROM ContentDocument WHERE Id IN :documentIds]);
    // Product names are queried separately.
    Map<Id, Product2> products = new Map<Id, Product2>([SELECT Id, Name FROM Product2 WHERE Id IN :productIds]);

    Map<String, String> labelByKey = new Map<String, String>();
    Map<String, Id> versionByKey = new Map<String, Id>();
    List<String> keys = new List<String>();
    for (QuoteLineItem line : lines) {
      ContentDocument document = documents.get((Id) line.Configuration_Snapshot_Id__c);
      if (document == null || document.LatestPublishedVersionId == null) {
        continue;
      }
      Product2 product = products.get(line.Product2Id);
      String label = product == null ? '' : product.Name;
      // Keyed by name and line Id, since two lines of the same bundle is the case this method exists to handle.
      String key = label + '|' + line.Id;
      keys.add(key);
      labelByKey.put(key, label);
      versionByKey.put(key, document.LatestPublishedVersionId);
    }
    // Sorted so the PDF does not reorder itself between saves.
    keys.sort();

    // Counted so "(1 of 2)" appears only where a product name actually repeats and cannot tell two drawings apart on its own.
    Map<String, Integer> totalPerLabel = new Map<String, Integer>();
    for (String key : keys) {
      String label = labelByKey.get(key);
      totalPerLabel.put(label, (totalPerLabel.get(label) == null ? 0 : totalPerLabel.get(label)) + 1);
    }
    Map<String, Integer> seenPerLabel = new Map<String, Integer>();

    List<String> blocks = new List<String>();
    for (String key : keys) {
      String label = labelByKey.get(key);
      // Captioned only when there is more than one drawing, so a single-bundle quote prints exactly as before.
      if (keys.size() > 1 && String.isNotBlank(label)) {
        Integer total = totalPerLabel.get(label);
        String caption = label;
        if (total > 1) {
          Integer n = (seenPerLabel.get(label) == null ? 0 : seenPerLabel.get(label)) + 1;
          seenPerLabel.put(label, n);
          caption += ' (' + n + ' of ' + total + ')';
        }
        blocks.add('<p><b>' + caption.escapeHtml4() + '</b></p>');
      }
      // Width only, so the aspect ratio survives whatever canvas size captured it.
      blocks.add('<img src="/sfc/servlet.shepherd/version/download/' + versionByKey.get(key) + '" alt="Configured product" width="600"/>');
    }

    update new Quote(Id = quoteId, Saved_Configuration__c = blocks.isEmpty() ? null : String.join(blocks, ''));
  }

  // The line's configuration as it stands in the database now.
  public static String currentPayload(Id quoteLineId) {
    List<QuoteLineItem> roots = [SELECT Id, QuoteId, Product2Id, Quantity FROM QuoteLineItem WHERE Id = :quoteLineId LIMIT 1];
    return roots.isEmpty() ? null : describeConfiguration(roots[0]).payload;
  }

  // Hash of what the customer agreed to, compared at read time to detect a quote changed after acceptance.
  public static String configurationFingerprint(Id quoteId) {
    if (quoteId == null) {
      return null;
    }
    // QuoteId is selected because describeConfiguration re-queries the children by it, and reading an unselected field throws.
    List<QuoteLineItem> lines = [SELECT Id, QuoteId, Product2Id, Quantity, UnitPrice, TotalPrice, ParentQuoteLineItemId FROM QuoteLineItem WHERE QuoteId = :quoteId];
    if (lines.isEmpty()) {
      return null;
    }

    Set<Id> parentIds = new Set<Id>();
    for (QuoteLineItem line : lines) {
      if (line.ParentQuoteLineItemId != null) {
        parentIds.add(line.ParentQuoteLineItemId);
      }
    }

    List<String> parts = new List<String>();
    for (QuoteLineItem line : lines) {
      String configuration = '';
      // Only a configured bundle carries one, and it is what distinguishes two lines of the same product at the same price but different builds.
      if (line.ParentQuoteLineItemId == null && parentIds.contains(line.Id)) {
        // IncludeCapturedAt=false, so the hash depends only on what was configured and never on when it was read.
        String payload = describeConfiguration(line, false).payload;
        configuration = payload == null ? '' : payload;
      }
      parts.add(
        String.valueOf(line.Product2Id) +
          '|' +
          String.valueOf(line.Quantity) +
          '|' +
          String.valueOf(line.UnitPrice) +
          '|' +
          String.valueOf(line.TotalPrice) +
          '|' +
          String.valueOf(line.ParentQuoteLineItemId) +
          '|' +
          configuration
      );
    }
    // Sorted, because SOQL order is not guaranteed and an unstable order would hash differently on every read.
    parts.sort();

    Blob digest = Crypto.generateDigest('SHA-256', Blob.valueOf(String.join(parts, '\n')));
    return EncodingUtil.convertToHex(digest);
  }

  // Saves a base64 PNG as a file attached to any record, returning its ContentDocumentId.
  public static Id saveSnapshot(Id targetRecordId, String base64Png, String fileName) {
    if (targetRecordId == null) {
      throw new AuraHandledException('targetRecordId is required.');
    }
    if (String.isBlank(base64Png)) {
      throw new AuraHandledException('base64Png is required.');
    }
    Id existingDocumentId = existingDocumentId(targetRecordId, fileName);

    ContentVersion snapshot = new ContentVersion(Title = fileName, PathOnClient = fileName, VersionData = EncodingUtil.base64Decode(stripDataUrlPrefix(base64Png)));
    if (existingDocumentId != null) {
      snapshot.ContentDocumentId = existingDocumentId;
    }
    insert snapshot;

    if (existingDocumentId != null) {
      return existingDocumentId;
    }
    Id documentId = [SELECT ContentDocumentId FROM ContentVersion WHERE Id = :snapshot.Id].ContentDocumentId;
    insert new ContentDocumentLink(ContentDocumentId = documentId, LinkedEntityId = targetRecordId, ShareType = 'V', Visibility = 'AllUsers');
    return documentId;
  }

  // Copies the configuration artefacts from each order product's source quote line.
  public static void applyQuoteLineConfiguration(List<OrderItem> orderItems) {
    Set<Id> quoteLineIds = new Set<Id>();
    for (OrderItem item : orderItems) {
      if (item.QuoteLineItemId != null && String.isBlank(item.Configured_SKU__c)) {
        quoteLineIds.add(item.QuoteLineItemId);
      }
    }
    if (quoteLineIds.isEmpty()) {
      return;
    }
    Map<Id, QuoteLineItem> sources = new Map<Id, QuoteLineItem>(
      [
        SELECT Id, Configured_SKU__c, Configuration_Payload__c, Configuration_Snapshot_Id__c
        FROM QuoteLineItem
        WHERE Id IN :quoteLineIds AND Configured_SKU__c != NULL
      ]
    );
    for (OrderItem item : orderItems) {
      QuoteLineItem source = sources.get(item.QuoteLineItemId);
      if (source == null || String.isNotBlank(item.Configured_SKU__c)) {
        continue;
      }
      item.Configured_SKU__c = source.Configured_SKU__c;
      item.Configuration_Payload__c = source.Configuration_Payload__c;
      item.Configuration_Snapshot_Id__c = source.Configuration_Snapshot_Id__c;
    }
  }

  // Stable per line, which is what lets a re-save supersede rather than duplicate.
  private static String snapshotFileName(Id quoteLineId) {
    return 'Configuration-' + quoteLineId + '.png';
  }

  // A canvas toDataURL() result arrives prefixed with `data:image/png;base64,`.
  private static String stripDataUrlPrefix(String base64Png) {
    Integer marker = base64Png.indexOf(BASE64_MARKER);
    return marker < 0 ? base64Png : base64Png.substring(marker + BASE64_MARKER.length());
  }

  private static Id existingDocumentId(Id targetRecordId, String fileName) {
    for (ContentDocumentLink link : [SELECT ContentDocumentId, ContentDocument.Title FROM ContentDocumentLink WHERE LinkedEntityId = :targetRecordId]) {
      if (link.ContentDocument != null && fileName.equals(link.ContentDocument.Title)) {
        return link.ContentDocumentId;
      }
    }
    return null;
  }

  private static ConfigurationSummary describeConfiguration(QuoteLineItem root) {
    return describeConfiguration(root, true);
  }

  // Builds the SKU and payload from the root line, its components and their attributes.
  private static ConfigurationSummary describeConfiguration(QuoteLineItem root, Boolean includeCapturedAt) {
    // ParentQuoteLineItemId is only filterable alongside QuoteId, and only as a single-value predicate.
    List<QuoteLineItem> components = [SELECT Id, Product2Id, Quantity FROM QuoteLineItem WHERE QuoteId = :root.QuoteId AND ParentQuoteLineItemId = :root.Id];

    Set<Id> productIds = new Set<Id>{ root.Product2Id };
    for (QuoteLineItem component : components) {
      productIds.add(component.Product2Id);
    }
    productIds.remove(null);
    Map<Id, Product2> products = new Map<Id, Product2>([SELECT Id, Name, ProductCode FROM Product2 WHERE Id IN :productIds]);

    // The root line and its components.
    Set<Id> attributeLineIds = new Set<Id>{ root.Id };
    for (QuoteLineItem component : components) {
      attributeLineIds.add(component.Id);
    }
    List<QuoteLineItemAttribute> attributes = [
      SELECT Id, QuoteLineItemId, AttributeDefinitionId, AttributeName, AttributeValue, AttributePicklistValueId
      FROM QuoteLineItemAttribute
      WHERE QuoteLineItemId IN :attributeLineIds
    ];
    Set<Id> definitionIds = new Set<Id>();
    for (QuoteLineItemAttribute attribute : attributes) {
      definitionIds.add(attribute.AttributeDefinitionId);
    }
    definitionIds.remove(null);
    Map<Id, AttributeDefinition> definitions = new Map<Id, AttributeDefinition>([SELECT Id, Code FROM AttributeDefinition WHERE Id IN :definitionIds]);

    ConfigurationSummary summary = new ConfigurationSummary();
    summary.sku = buildSku(root, components, products, attributes, definitions);
    summary.payload = buildPayload(root, components, products, attributes, definitions, includeCapturedAt);
    return summary;
  }

  // Root product code followed by its component codes, sorted so the same configuration always produces the same SKU.
  private static String buildSku(
    QuoteLineItem root,
    List<QuoteLineItem> components,
    Map<Id, Product2> products,
    List<QuoteLineItemAttribute> attributes,
    Map<Id, AttributeDefinition> definitions
  ) {
    // Some manufacturers' part number is the configuration.
    String template = ProductConfigProvider.skuTemplateForProduct(root.Product2Id);
    if (String.isNotBlank(template)) {
      return renderSkuTemplate(template, attributes, definitions);
    }

    List<String> componentCodes = new List<String>();
    for (QuoteLineItem component : components) {
      componentCodes.add(productCode(component.Product2Id, products));
    }
    componentCodes.sort();

    String sku = productCode(root.Product2Id, products);
    if (!componentCodes.isEmpty()) {
      sku += '+' + String.join(componentCodes, '+');
    }
    return sku.length() > SKU_MAX_LENGTH ? sku.substring(0, SKU_MAX_LENGTH) : sku;
  }

  // Fills {ATTRIBUTE_CODE} placeholders in a SKU template from the root line's and components' attribute values.
  @TestVisible
  private static String renderSkuTemplate(String template, List<QuoteLineItemAttribute> attributes, Map<Id, AttributeDefinition> definitions) {
    Map<String, String> valueByCode = new Map<String, String>();
    for (QuoteLineItemAttribute attribute : attributes) {
      AttributeDefinition definition = definitions.get(attribute.AttributeDefinitionId);
      if (definition == null || String.isBlank(definition.Code)) {
        continue;
      }
      // First value wins, and the root's attributes are gathered first.
      if (!valueByCode.containsKey(definition.Code) && String.isNotBlank(attribute.AttributeValue)) {
        valueByCode.put(definition.Code, attribute.AttributeValue);
      }
    }

    String rendered = template;
    Matcher tokens = Pattern.compile('\\{([A-Za-z0-9_|]+)\\}').matcher(template);
    while (tokens.find()) {
      String token = tokens.group(1);
      // A token may list alternatives and the first that resolves wins, for a segment supplied by a different attribute depending on the configuration.
      String value;
      for (String code : token.split('\\|')) {
        String candidate = valueByCode.get(code.trim());
        if (String.isNotBlank(candidate)) {
          value = candidate;
          break;
        }
      }
      rendered = rendered.replace('{' + token + '}', String.isBlank(value) ? '?' : value);
    }
    return rendered.length() > SKU_MAX_LENGTH ? rendered.substring(0, SKU_MAX_LENGTH) : rendered;
  }

  private static String buildPayload(
    QuoteLineItem root,
    List<QuoteLineItem> components,
    Map<Id, Product2> products,
    List<QuoteLineItemAttribute> attributes,
    Map<Id, AttributeDefinition> definitions,
    Boolean includeCapturedAt
  ) {
    JSONGenerator json = JSON.createGenerator(false);
    json.writeStartObject();
    json.writeNumberField('version', PAYLOAD_VERSION);
    json.writeStringField('quoteLineId', root.Id);
    json.writeStringField('productCode', productCode(root.Product2Id, products));
    json.writeStringField('productName', productName(root.Product2Id, products));
    json.writeNumberField('quantity', root.Quantity == null ? 1 : root.Quantity);
    // Omitted for the fingerprint, which must not depend on when it was read.
    if (includeCapturedAt) {
      json.writeStringField('capturedAt', String.valueOf(Datetime.now().formatGmt('yyyy-MM-dd\'T\'HH:mm:ss\'Z\'')));
    }

    json.writeFieldName('components');
    json.writeStartArray();
    for (QuoteLineItem component : components) {
      json.writeStartObject();
      json.writeStringField('quoteLineId', component.Id);
      json.writeStringField('productCode', productCode(component.Product2Id, products));
      json.writeStringField('productName', productName(component.Product2Id, products));
      json.writeNumberField('quantity', component.Quantity == null ? 1 : component.Quantity);
      json.writeEndObject();
    }
    json.writeEndArray();

    json.writeFieldName('attributes');
    json.writeStartArray();
    for (QuoteLineItemAttribute attribute : attributes) {
      AttributeDefinition definition = definitions.get(attribute.AttributeDefinitionId);
      json.writeStartObject();
      // Which line owns this value.
      json.writeStringField('quoteLineId', String.valueOf(attribute.QuoteLineItemId));
      // The Code is the org-portable identifier; the Id is not stable across orgs.
      json.writeStringField('code', definition == null ? '' : definition.Code);
      json.writeStringField('name', attribute.AttributeName);
      json.writeStringField('value', attribute.AttributeValue);
      json.writeStringField('picklistValueId', attribute.AttributePicklistValueId == null ? '' : String.valueOf(attribute.AttributePicklistValueId));
      json.writeEndObject();
    }
    json.writeEndArray();

    json.writeEndObject();
    return json.getAsString();
  }

  private static String productCode(Id productId, Map<Id, Product2> products) {
    Product2 product = products.get(productId);
    if (product != null && String.isNotBlank(product.ProductCode)) {
      return product.ProductCode;
    }
    return productId == null ? '' : String.valueOf(productId);
  }

  private static String productName(Id productId, Map<Id, Product2> products) {
    Product2 product = products.get(productId);
    return product == null || product.Name == null ? '' : product.Name;
  }
}
