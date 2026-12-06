// Developed by Aadhar Agarwal
// Builds the viewer-config JSON for a product from Configurator_Asset__mdt records.

// Inherited sharing so the guest-facing showroom path is not re-scoped by sharing the guest does not have.
public inherited sharing class ProductConfigProvider {
  // The SKU template authored on a product's base-product record, or null when it has none.
  public static String skuTemplateForProduct(Id productId) {
    if (productId == null) {
      return null;
    }
    List<Product2> products = [SELECT ProductCode FROM Product2 WHERE Id = :productId LIMIT 1];
    if (products.isEmpty() || String.isBlank(products[0].ProductCode)) {
      return null;
    }
    String code = products[0].ProductCode;
    List<Configurator_Asset__mdt> frames = [SELECT Sku_Template__c FROM Configurator_Asset__mdt WHERE Option_Code__c = :code AND Is_Frame__c = TRUE LIMIT 1];
    return frames.isEmpty() || String.isBlank(frames[0].Sku_Template__c) ? null : frames[0].Sku_Template__c;
  }

  // Viewer config for whichever product is being configured, resolved from the Product2 Id the configurator flow supplies.
  @AuraEnabled(cacheable=true)
  public static String getViewerConfigForProduct(String productId) {
    if (String.isBlank(productId)) {
      throw new AuraHandledException('productId is required.');
    }
    List<Product2> products = [SELECT Name, ProductCode FROM Product2 WHERE Id = :productId LIMIT 1];
    if (products.isEmpty() || String.isBlank(products[0].ProductCode)) {
      return getViewerConfig(null, null);
    }
    String productCode = products[0].ProductCode;

    // The base-product record for this product names the family every other record belongs to.
    List<Configurator_Asset__mdt> frames = [SELECT Product_Family__c FROM Configurator_Asset__mdt WHERE Option_Code__c = :productCode AND Is_Frame__c = TRUE LIMIT 1];
    return getViewerConfig(frames.isEmpty() ? null : frames[0].Product_Family__c, products[0].Name);
  }

  // Whether the viewer offers its placement-authoring controls to the running user.
  @AuraEnabled
  public static Boolean isPlacementModeEnabled() {
    Configurator_Admin__c settings = Configurator_Admin__c.getInstance();
    if (settings != null && settings.Enable_Placement_Mode__c == true) {
      return true;
    }
    // A direct query, because getInstance().Id is null even when the record exists.
    Boolean configured = !([SELECT Id FROM Configurator_Admin__c LIMIT 1].isEmpty());
    return configured ? false : null;
  }

  @AuraEnabled(cacheable=true)
  public static String getViewerConfig(String productFamily) {
    return getViewerConfig(productFamily, null);
  }

  // `configure` returning catalog data, which it does not on the Browse Catalog launch path.
  private static String getViewerConfig(String productFamily, String productName) {
    if (String.isBlank(productFamily)) {
      // An unknown or unmapped product returns a valid empty config.
      Map<String, Object> empty = buildViewerConfig(productFamily, new List<Configurator_Asset__mdt>());
      putIfNotBlank(empty, 'productName', productName);
      return JSON.serialize(empty);
    }

    List<Configurator_Asset__mdt> assets = [
      SELECT
        DeveloperName,
        MasterLabel,
        Record_Type__c,
        Option_Code__c,
        Mode__c,
        Step_Key__c,
        Model_Asset_URL__c,
        Usdz_Asset_URL__c,
        Slot_Size__c,
        Position__c,
        Rotation__c,
        Attribute_Code__c,
        Attribute_Value__c,
        Target__c,
        Color_Hex__c,
        Target_Node__c,
        Sequence__c,
        Is_Frame__c
      FROM Configurator_Asset__mdt
      WHERE Product_Family__c = :productFamily
      ORDER BY Sequence__c ASC
    ];

    // Serialized without suppressApexObjectNulls so mode and frame stay present as explicit JSON nulls.
    Map<String, Object> config = buildViewerConfig(productFamily, assets);
    putIfNotBlank(config, 'productName', productName);
    return JSON.serialize(config);
  }

  // One style to apply to one target when one attribute value is active.
  @TestVisible
  private class StyleEntry {
    public String recordName;
    public String attributeCode;
    public String attributeValue;
    public String target;
    public String colorHex;
    public String targetNode;
    public String assetUrl;
    public Map<String, Object> attachOffset;
    public Map<String, Object> attachRotation;
  }

  @TestVisible
  private static Map<String, Object> buildViewerConfig(String productFamily, List<Configurator_Asset__mdt> assets) {
    Configurator_Asset__mdt frameRecord;
    List<Configurator_Asset__mdt> optionRecords = new List<Configurator_Asset__mdt>();
    List<StyleEntry> styleEntries = new List<StyleEntry>();

    for (Configurator_Asset__mdt record : assets) {
      if (record.Record_Type__c == 'Style Rule') {
        StyleEntry entry = new StyleEntry();
        entry.recordName = record.DeveloperName;
        entry.attributeCode = record.Attribute_Code__c;
        entry.attributeValue = record.Attribute_Value__c;
        entry.target = record.Target__c;
        entry.colorHex = record.Color_Hex__c;
        // Which meshes inside the target this colour touches; blank means all of them.
        entry.targetNode = record.Target_Node__c;
        entry.assetUrl = resolveAssetUrl(record.Model_Asset_URL__c);
        // A style rule may also move its target.
        entry.attachOffset = parseOffset(record.Position__c);
        entry.attachRotation = parseOffset(record.Rotation__c);
        styleEntries.add(entry);
      } else if (record.Is_Frame__c) {
        frameRecord = record;
      } else {
        optionRecords.add(record);
      }
    }

    // Placement mode is a property of the whole family, so it is read only from the base product.
    String mode = frameRecord != null ? frameRecord.Mode__c : null;

    Map<String, Object> config = new Map<String, Object>();
    config.put('productFamily', productFamily);
    config.put('mode', mode);
    config.put('frame', frameRecord != null ? toFrameMap(frameRecord, mode) : null);
    config.put('steps', buildSteps(optionRecords, mode));
    config.put('attributes', buildAttributes(styleEntries));
    return config;
  }

  // Turns attribute-value styling records into the viewer's attribute map, keyed by AttributeDefinition Id.
  private static Map<String, Object> buildAttributes(List<StyleEntry> styleEntries) {
    Map<String, Object> attributes = new Map<String, Object>();
    if (styleEntries.isEmpty()) {
      return attributes;
    }

    Set<String> codes = new Set<String>();
    for (StyleEntry entry : styleEntries) {
      codes.add(entry.attributeCode);
    }
    Map<String, AttributeDefinition> definitionByCode = queryDefinitionsByCode(codes);
    return buildAttributes(styleEntries, definitionByCode, queryPicklistValueIds(definitionByCode.values()));
  }

  // Split out so the mapping logic stays unit-testable.
  private static Map<String, AttributeDefinition> queryDefinitionsByCode(Set<String> codes) {
    Map<String, AttributeDefinition> definitionByCode = new Map<String, AttributeDefinition>();
    for (AttributeDefinition definition : [SELECT Id, Code, Label, PicklistId FROM AttributeDefinition WHERE Code IN :codes]) {
      definitionByCode.put(definition.Code, definition);
    }
    return definitionByCode;
  }

  // Maps each picklist value's display text to its AttributePicklistValue Id, keyed "<picklistId>|<value>".
  private static Map<String, Id> queryPicklistValueIds(List<AttributeDefinition> definitions) {
    Set<Id> picklistIds = new Set<Id>();
    for (AttributeDefinition definition : definitions) {
      if (definition.PicklistId != null) {
        picklistIds.add(definition.PicklistId);
      }
    }
    Map<String, Id> idByPicklistAndValue = new Map<String, Id>();
    if (picklistIds.isEmpty()) {
      return idByPicklistAndValue;
    }
    for (AttributePicklistValue picklistValue : [SELECT Id, Value, PicklistId FROM AttributePicklistValue WHERE PicklistId IN :picklistIds]) {
      idByPicklistAndValue.put(picklistValue.PicklistId + '|' + picklistValue.Value, picklistValue.Id);
    }
    return idByPicklistAndValue;
  }

  @TestVisible
  private static Map<String, Object> buildAttributes(List<StyleEntry> styleEntries, Map<String, AttributeDefinition> definitionByCode, Map<String, Id> picklistValueIds) {
    Map<String, Object> attributes = new Map<String, Object>();
    Set<String> seenValues = new Set<String>();
    for (StyleEntry record : styleEntries) {
      AttributeDefinition definition = definitionByCode.get(record.attributeCode);
      if (definition == null) {
        continue;
      }
      String attributeId = String.valueOf(definition.Id);
      Map<String, Object> entry = (Map<String, Object>) attributes.get(attributeId);
      if (entry == null) {
        entry = new Map<String, Object>{
          'attributeId' => attributeId,
          'attributeCode' => definition.Code,
          'label' => definition.Label,
          'valueStyles' => new Map<String, Object>(),
          // A canonical ordered list of authored values.
          'values' => new List<Object>()
        };
        attributes.put(attributeId, entry);
      }
      Map<String, Object> valueStyles = (Map<String, Object>) entry.get('valueStyles');
      Map<String, Object> style = new Map<String, Object>();
      // Which record this style came from.
      putIfNotBlank(style, 'metadataRecordName', record.recordName);
      putIfNotBlank(style, 'colorHex', record.colorHex);
      putIfNotBlank(style, 'targetNode', record.targetNode);
      putIfNotBlank(style, 'assetUrl', record.assetUrl);
      // A swapped-in model rarely shares the original's origin.
      if (record.attachOffset != null) {
        style.put('attachOffset', record.attachOffset);
      }
      if (record.attachRotation != null) {
        style.put('attachRotation', record.attachRotation);
      }
      // Which part of the model this applies to: 'frame', an option code, a component group name, or blank for everything.
      putIfNotBlank(style, 'target', record.target);

      // A list per value, not one style: one attribute value routinely says several things, one entry per target.
      List<Object> stylesForValue = (List<Object>) valueStyles.get(record.attributeValue);
      if (stylesForValue == null) {
        stylesForValue = new List<Object>();
        valueStyles.put(record.attributeValue, stylesForValue);
      }
      stylesForValue.add(style);

      // The same list under the AttributePicklistValue Id.
      Id picklistValueId = picklistValueIds.get(definition.PicklistId + '|' + record.attributeValue);
      if (picklistValueId != null) {
        valueStyles.put(String.valueOf(picklistValueId), stylesForValue);
      }

      // One entry per value however many records target it, since this drives a picker.
      if (!seenValues.contains(attributeId + '|' + record.attributeValue)) {
        seenValues.add(attributeId + '|' + record.attributeValue);
        Map<String, Object> valueEntry = new Map<String, Object>{ 'value' => record.attributeValue };
        if (picklistValueId != null) {
          valueEntry.put('picklistValueId', String.valueOf(picklistValueId));
        }
        ((List<Object>) entry.get('values')).add(valueEntry);
      }
    }
    return attributes;
  }

  private static Map<String, Object> toFrameMap(Configurator_Asset__mdt record, String mode) {
    Map<String, Object> frame = new Map<String, Object>();
    frame.put('optionCode', record.Option_Code__c);
    // Fallback title for the viewer's header when RCA's catalog is unavailable.
    putIfNotBlank(frame, 'label', record.MasterLabel);
    // Named in the Arrange panel's help text so an admin can find the record to edit.
    putIfNotBlank(frame, 'metadataRecordName', record.DeveloperName);
    putIfNotBlank(frame, 'assetUrl', resolveAssetUrl(record.Model_Asset_URL__c));
    putIfNotBlank(frame, 'usdzUrl', resolveAssetUrl(record.Usdz_Asset_URL__c));
    if (mode == 'slot' && record.Slot_Size__c != null) {
      frame.put('slots', record.Slot_Size__c.intValue());
    }
    return frame;
  }

  // Maps each of a bundle's ProductRelatedComponent Ids to its component ProductCode.
  @AuraEnabled(cacheable=true)
  public static Map<String, String> getComponentOptionCodes(String frameOptionCode) {
    Map<String, String> optionCodeByRelatedComponentId = new Map<String, String>();
    if (String.isBlank(frameOptionCode)) {
      return optionCodeByRelatedComponentId;
    }
    for (ProductRelatedComponent component : [SELECT Id, ChildProduct.ProductCode FROM ProductRelatedComponent WHERE ParentProduct.ProductCode = :frameOptionCode]) {
      if (component.ChildProduct?.ProductCode != null) {
        optionCodeByRelatedComponentId.put(String.valueOf(component.Id), component.ChildProduct.ProductCode);
      }
    }
    return optionCodeByRelatedComponentId;
  }

  // Groups options by Step_Key__c, preserving the query's Sequence__c order both across steps and within each step.
  private static List<Object> buildSteps(List<Configurator_Asset__mdt> optionRecords, String mode) {
    List<String> stepOrder = new List<String>();
    Map<String, List<Object>> optionsByStep = new Map<String, List<Object>>();
    for (Configurator_Asset__mdt record : optionRecords) {
      String stepKey = record.Step_Key__c;
      if (!optionsByStep.containsKey(stepKey)) {
        optionsByStep.put(stepKey, new List<Object>());
        stepOrder.add(stepKey);
      }
      optionsByStep.get(stepKey).add(toOptionMap(record, mode));
    }

    List<Object> steps = new List<Object>();
    for (String stepKey : stepOrder) {
      Map<String, Object> step = new Map<String, Object>();
      step.put('stepKey', stepKey);
      step.put('options', optionsByStep.get(stepKey));
      steps.add(step);
    }
    return steps;
  }

  private static Map<String, Object> toOptionMap(Configurator_Asset__mdt record, String mode) {
    Map<String, Object> option = new Map<String, Object>();
    option.put('optionCode', record.Option_Code__c);
    // Shown on the model's hotspot pill; the viewer falls back to the option code when blank.
    putIfNotBlank(option, 'label', record.MasterLabel);
    // Used by the Arrange panel's help text to say where to paste a coordinate.
    putIfNotBlank(option, 'metadataRecordName', record.DeveloperName);
    putIfNotBlank(option, 'assetUrl', resolveAssetUrl(record.Model_Asset_URL__c));
    putIfNotBlank(option, 'usdzUrl', resolveAssetUrl(record.Usdz_Asset_URL__c));
    option.put('sequence', record.Sequence__c != null ? record.Sequence__c.intValue() : 0);
    if (mode == 'slot' && record.Slot_Size__c != null) {
      option.put('slotSize', record.Slot_Size__c.intValue());
    } else if (mode == 'attach') {
      // Parsed here rather than in the viewer.
      Map<String, Object> offset = parseOffset(record.Position__c);
      if (offset != null) {
        option.put('attachOffset', offset);
      }
      // Same three-number shape, read as degrees rather than metres.
      Map<String, Object> rotation = parseOffset(record.Rotation__c);
      if (rotation != null) {
        option.put('attachRotation', rotation);
      }
    }
    return option;
  }

  // "x,y,z" to {x, y, z}.
  @TestVisible
  private static Map<String, Object> parseOffset(String raw) {
    if (String.isBlank(raw)) {
      return null;
    }
    List<String> parts = raw.split(',');
    if (parts.size() != 3) {
      return null;
    }
    try {
      return new Map<String, Object>{ 'x' => Decimal.valueOf(parts[0].trim()), 'y' => Decimal.valueOf(parts[1].trim()), 'z' => Decimal.valueOf(parts[2].trim()) };
    } catch (Exception e) {
      return null;
    }
  }

  // Resolves the Product2, PricebookEntry and ProductSellingModel Ids an addedNodes call needs, for a set of Option_Code__c values.
  @AuraEnabled(cacheable=true)
  public static Map<String, Map<String, String>> getAddableProductRefs(List<String> optionCodes, Id transactionId) {
    Map<String, Map<String, String>> result = new Map<String, Map<String, String>>();
    if (optionCodes == null || optionCodes.isEmpty() || transactionId == null) {
      return result;
    }

    List<Quote> transactions = [SELECT Pricebook2Id FROM Quote WHERE Id = :transactionId LIMIT 1];
    if (transactions.isEmpty() || transactions[0].Pricebook2Id == null) {
      return result;
    }
    Id pricebookId = transactions[0].Pricebook2Id;

    Map<Id, String> codeByProductId = new Map<Id, String>();
    for (Product2 product : [SELECT Id, ProductCode FROM Product2 WHERE ProductCode IN :optionCodes]) {
      codeByProductId.put(product.Id, product.ProductCode);
    }
    if (codeByProductId.isEmpty()) {
      return result;
    }

    Map<Id, Id> pricebookEntryIdByProductId = new Map<Id, Id>();
    Map<Id, Decimal> unitPriceByProductId = new Map<Id, Decimal>();
    for (PricebookEntry entry : [
      SELECT Id, Product2Id, UnitPrice
      FROM PricebookEntry
      WHERE Product2Id IN :codeByProductId.keySet() AND Pricebook2Id = :pricebookId AND IsActive = TRUE
    ]) {
      pricebookEntryIdByProductId.put(entry.Product2Id, entry.Id);
      unitPriceByProductId.put(entry.Product2Id, entry.UnitPrice);
    }

    Map<Id, Id> sellingModelIdByProductId = new Map<Id, Id>();
    for (ProductSellingModelOption option : [
      SELECT Product2Id, ProductSellingModelId
      FROM ProductSellingModelOption
      WHERE Product2Id IN :codeByProductId.keySet()
      ORDER BY Product2Id, IsDefault DESC
    ]) {
      if (!sellingModelIdByProductId.containsKey(option.Product2Id)) {
        sellingModelIdByProductId.put(option.Product2Id, option.ProductSellingModelId);
      }
    }

    for (Id productId : codeByProductId.keySet()) {
      if (!pricebookEntryIdByProductId.containsKey(productId) || !sellingModelIdByProductId.containsKey(productId)) {
        continue;
      }
      Map<String, String> refs = new Map<String, String>();
      refs.put('productId', productId);
      refs.put('pricebookEntryId', pricebookEntryIdByProductId.get(productId));
      refs.put('productSellingModelId', sellingModelIdByProductId.get(productId));
      // Seeds the added node's UnitPrice; RCA re-prices the transaction on save regardless.
      Decimal unitPrice = unitPriceByProductId.get(productId);
      if (unitPrice != null) {
        refs.put('unitPrice', String.valueOf(unitPrice));
      }
      result.put(codeByProductId.get(productId), refs);
    }

    return result;
  }

  private static void putIfNotBlank(Map<String, Object> target, String key, String value) {
    if (String.isNotBlank(value)) {
      target.put(key, value);
    }
  }

  private class ResourceRef {
    String qualifiedName;
    Long version;
  }

  private static Map<String, ResourceRef> resourcesByUnqualifiedName;

  // Resolves a stored asset reference to a URL.
  private static String resolveAssetUrl(String stored) {
    if (String.isBlank(stored)) {
      return null;
    }
    if (stored.startsWithIgnoreCase('http://') || stored.startsWithIgnoreCase('https://') || stored.startsWith('/')) {
      return stored;
    }
    // Queried once per transaction rather than per record.
    if (resourcesByUnqualifiedName == null) {
      resourcesByUnqualifiedName = new Map<String, ResourceRef>();
      // Guarded because the guest showroom runs this too: unversioned URLs still load, a broken showroom does not.
      try {
        for (StaticResource resource : [SELECT Name, NamespacePrefix, SystemModstamp FROM StaticResource]) {
          ResourceRef ref = new ResourceRef();
          Boolean alreadyQualified = resource.Name.contains('__');
          ref.qualifiedName = String.isNotBlank(resource.NamespacePrefix) && !alreadyQualified ? resource.NamespacePrefix + '__' + resource.Name : resource.Name;
          ref.version = resource.SystemModstamp.getTime();
          String unqualified = alreadyQualified ? resource.Name.substringAfter('__') : resource.Name;
          resourcesByUnqualifiedName.put(unqualified, ref);
        }
      } catch (Exception e) {
        System.debug(LoggingLevel.WARN, 'Static resource versions unavailable, falling back to unversioned URLs: ' + e.getMessage());
      }
    }
    ResourceRef ref = resourcesByUnqualifiedName.get(stored);
    return ref == null ? '/resource/' + stored : '/resource/' + String.valueOf(ref.version) + '/' + ref.qualifiedName;
  }
}
