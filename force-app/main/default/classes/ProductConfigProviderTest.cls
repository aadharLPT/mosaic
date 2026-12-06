// Developed by Aadhar Agarwal
// Unit tests for ProductConfigProvider.

@IsTest
private class ProductConfigProviderTest {
  // Asserts an asset URL points at the named static resource.
  private static void assertResourceUrl(String resourceName, Object actual) {
    String url = (String) actual;
    System.assertNotEquals(null, url, 'Expected an asset URL for ' + resourceName);
    System.assert(url.startsWith('/resource/'), 'Not a static resource URL: ' + url);
    String lastSegment = url.substringAfterLast('/');
    String unqualified = lastSegment.contains('__') ? lastSegment.substringAfter('__') : lastSegment;
    System.assertEquals(resourceName, unqualified, 'Expected a URL for ' + resourceName + ' but got ' + url);
  }

  @IsTest
  static void testGetViewerConfig_KnownFamily_ReturnsSchemaValidShape() {
    Test.startTest();
    String configJson = ProductConfigProvider.getViewerConfig('Medical_Cart');
    Test.stopTest();

    Map<String, Object> config = (Map<String, Object>) JSON.deserializeUntyped(configJson);
    System.assertEquals('Medical_Cart', config.get('productFamily'));
    System.assertEquals('attach', config.get('mode'));

    Map<String, Object> frame = (Map<String, Object>) config.get('frame');
    System.assertEquals('MCART-HIGH', frame.get('optionCode'));
    assertResourceUrl('medCartBaseCart', frame.get('assetUrl'));
    System.assertEquals(false, frame.containsKey('slots'), 'Attach mode carries no slot count');

    List<Object> steps = (List<Object>) config.get('steps');
    System.assert(!steps.isEmpty(), 'Expected at least one component group');

    Map<String, Map<String, Object>> optionByCode = new Map<String, Map<String, Object>>();
    for (Object stepObj : steps) {
      Map<String, Object> step = (Map<String, Object>) stepObj;
      for (Object optObj : (List<Object>) step.get('options')) {
        Map<String, Object> option = (Map<String, Object>) optObj;
        optionByCode.put((String) option.get('optionCode'), option);
      }
    }

    Map<String, Object> ivPole = optionByCode.get('IV-POLE');
    System.assertNotEquals(null, ivPole, 'Expected the IV pole accessory option');
    assertResourceUrl('medCartIvPole', ivPole.get('assetUrl'));
    System.assertEquals(false, ivPole.containsKey('slotSize'), 'Attach mode options carry no slot size');

    // Attribute styling depends on a real AttributeDefinition query.
    System.assertEquals(true, config.containsKey('attributes'));
  }

  // A blank family returns a valid empty config.
  @IsTest
  static void testGetViewerConfig_BlankFamily_ReturnsEmptyConfig() {
    for (String blank : new List<String>{ null, '', '   ' }) {
      Map<String, Object> config = (Map<String, Object>) JSON.deserializeUntyped(ProductConfigProvider.getViewerConfig(blank));
      System.assertEquals(null, config.get('frame'), 'Blank family: ' + blank);
      System.assertEquals(null, config.get('mode'), 'Blank family: ' + blank);
      System.assertEquals(0, ((List<Object>) config.get('steps')).size());
    }
  }

  @IsTest
  static void testGetViewerConfig_UnknownFamily_ReturnsEmptyButValidConfig() {
    String configJson = ProductConfigProvider.getViewerConfig('Does_Not_Exist');
    Map<String, Object> config = (Map<String, Object>) JSON.deserializeUntyped(configJson);

    System.assertEquals('Does_Not_Exist', config.get('productFamily'));
    System.assertEquals(true, config.containsKey('mode'));
    System.assertEquals(null, config.get('mode'));
    System.assertEquals(true, config.containsKey('frame'));
    System.assertEquals(null, config.get('frame'));
    System.assertEquals(0, ((List<Object>) config.get('steps')).size());
  }

  @IsTest
  static void testBuildViewerConfig_AttachMode_ResolvesOffsetAndUsdzAndIgnoresSlotSize() {
    Configurator_Asset__mdt frame = new Configurator_Asset__mdt(
      Record_Type__c = 'Part',
      Option_Code__c = 'CART-WS',
      Mode__c = 'attach',
      Is_Frame__c = true,
      Model_Asset_URL__c = 'demoCartGlb',
      Usdz_Asset_URL__c = 'demoCartUsdz',
      Slot_Size__c = 99
    );
    // The part carries its own normal position, with no second record to join to.
    Configurator_Asset__mdt option = new Configurator_Asset__mdt(
      Record_Type__c = 'Part',
      Option_Code__c = 'W-DISPLAY',
      Is_Frame__c = false,
      Step_Key__c = 'Display',
      Sequence__c = 1,
      Position__c = '0.1,0.2,0.3',
      Slot_Size__c = 99
    );

    Map<String, Object> config = ProductConfigProvider.buildViewerConfig('Sample_Workstation', new List<Configurator_Asset__mdt>{ frame, option });

    Map<String, Object> frameMap = (Map<String, Object>) config.get('frame');
    assertResourceUrl('demoCartGlb', frameMap.get('assetUrl'));
    assertResourceUrl('demoCartUsdz', frameMap.get('usdzUrl'));
    System.assertEquals(false, frameMap.containsKey('slots'));

    List<Object> steps = (List<Object>) config.get('steps');
    Map<String, Object> step = (Map<String, Object>) steps[0];
    Map<String, Object> optionMap = (Map<String, Object>) ((List<Object>) step.get('options'))[0];
    Map<String, Object> offset = (Map<String, Object>) optionMap.get('attachOffset');
    System.assertEquals(0.1, offset.get('x'));
    System.assertEquals(false, optionMap.containsKey('slotSize'));
  }

  @IsTest
  static void testBuildViewerConfig_AbsoluteAssetUrl_PassedThroughUnchanged() {
    Configurator_Asset__mdt frame = new Configurator_Asset__mdt(
      Record_Type__c = 'Part',
      Option_Code__c = 'FRAME-X',
      Mode__c = 'slot',
      Is_Frame__c = true,
      Model_Asset_URL__c = 'https://cdn.example.com/frame-x.glb',
      Slot_Size__c = 5
    );

    Map<String, Object> config = ProductConfigProvider.buildViewerConfig('Family_X', new List<Configurator_Asset__mdt>{ frame });

    Map<String, Object> frameMap = (Map<String, Object>) config.get('frame');
    System.assertEquals('https://cdn.example.com/frame-x.glb', frameMap.get('assetUrl'));
  }

  @IsTest
  static void testBuildViewerConfig_MissingSequence_DefaultsToZero() {
    Configurator_Asset__mdt option = new Configurator_Asset__mdt(Record_Type__c = 'Part', Option_Code__c = 'NO-SEQ', Is_Frame__c = false, Step_Key__c = 'Misc');

    Map<String, Object> config = ProductConfigProvider.buildViewerConfig('Family_Y', new List<Configurator_Asset__mdt>{ option });

    List<Object> steps = (List<Object>) config.get('steps');
    Map<String, Object> step = (Map<String, Object>) steps[0];
    Map<String, Object> optionMap = (Map<String, Object>) ((List<Object>) step.get('options'))[0];
    System.assertEquals(0, optionMap.get('sequence'));
  }

  // An attribute record whose Code matches no AttributeDefinition in this org is skipped.
  @IsTest
  static void testBuildViewerConfig_AttributeRecordWithUnknownCode_IsOmitted() {
    Configurator_Asset__mdt colorValue = new Configurator_Asset__mdt(
      Record_Type__c = 'Style Rule',
      Attribute_Code__c = 'NO_SUCH_ATTRIBUTE_CODE',
      Attribute_Value__c = 'Graphite',
      Color_Hex__c = '#3A3A3C'
    );

    Map<String, Object> config = ProductConfigProvider.buildViewerConfig('Family_Z', new List<Configurator_Asset__mdt>{ colorValue });

    Map<String, Object> attributes = (Map<String, Object>) config.get('attributes');
    System.assertEquals(0, attributes.size(), 'Unresolvable code must be skipped.');
    // It must also not leak into steps as if it were a selectable option.
    System.assertEquals(0, ((List<Object>) config.get('steps')).size());
  }

  @IsTest
  static void testBuildViewerConfig_NoAttributeRecords_ReturnsEmptyMap() {
    Configurator_Asset__mdt option = new Configurator_Asset__mdt(Record_Type__c = 'Part', Option_Code__c = 'PLAIN', Is_Frame__c = false, Step_Key__c = 'Misc');

    Map<String, Object> config = ProductConfigProvider.buildViewerConfig('Family_Z', new List<Configurator_Asset__mdt>{ option });

    System.assertEquals(0, ((Map<String, Object>) config.get('attributes')).size());
  }

  private static ProductConfigProvider.StyleEntry styleEntry(String code, String value, String colorHex) {
    ProductConfigProvider.StyleEntry entry = new ProductConfigProvider.StyleEntry();
    entry.attributeCode = code;
    entry.attributeValue = value;
    entry.colorHex = colorHex;
    return entry;
  }

  // Exercises the resolvable path against a deserialized AttributeDefinition.
  @IsTest
  static void testBuildAttributes_KeysByAttributeDefinitionId_AndGroupsValues() {
    // Keyed by Id because that is what arrives on the configurator message channel.
    AttributeDefinition color = (AttributeDefinition) JSON.deserialize('{"Id":"0tj000000000001AAA","Code":"CHASSIS_COLOR","Label":"Chassis Color"}', AttributeDefinition.class);

    // Every kind of styling record is normalised to StyleEntry before this point, so the mapping is exercised on that shape.
    List<ProductConfigProvider.StyleEntry> records = new List<ProductConfigProvider.StyleEntry>{
      styleEntry('CHASSIS_COLOR', 'Graphite', '#3A3A3C'),
      styleEntry('CHASSIS_COLOR', 'Arctic White', '#E8E9EB'),
      styleEntry('UNKNOWN_CODE', 'Ignored', '#000000')
    };

    Map<String, Object> attributes = ProductConfigProvider.buildAttributes(records, new Map<String, AttributeDefinition>{ 'CHASSIS_COLOR' => color }, new Map<String, Id>());

    System.assertEquals(1, attributes.size(), 'Only the resolvable code should appear.');
    Map<String, Object> entry = (Map<String, Object>) attributes.get('0tj000000000001AAA');
    System.assertEquals('CHASSIS_COLOR', entry.get('attributeCode'));
    System.assertEquals('Chassis Color', entry.get('label'));

    Map<String, Object> valueStyles = (Map<String, Object>) entry.get('valueStyles');
    System.assertEquals(2, valueStyles.size(), 'Both values of one attribute group under a single entry.');
    // A list per value, not a single style, since one attribute value routinely says several things at once.
    System.assertEquals('#3A3A3C', firstStyle(valueStyles, 'Graphite').get('colorHex'));
    System.assertEquals('#E8E9EB', firstStyle(valueStyles, 'Arctic White').get('colorHex'));
  }

  private static Map<String, Object> firstStyle(Map<String, Object> valueStyles, String value) {
    return (Map<String, Object>) ((List<Object>) valueStyles.get(value))[0];
  }

  @TestSetup
  static void setupAddableRefData() {
    Product2 addable = new Product2(Name = 'Test Addable Option', ProductCode = 'TEST-ADDABLE', IsActive = true);
    Product2 noSellingModel = new Product2(Name = 'Test No Selling Model', ProductCode = 'TEST-NO-PSM', IsActive = true);
    insert new List<Product2>{ addable, noSellingModel };

    Id standardPricebookId = Test.getStandardPricebookId();
    update new Pricebook2(Id = standardPricebookId, IsActive = true);

    insert new List<PricebookEntry>{
      new PricebookEntry(Pricebook2Id = standardPricebookId, Product2Id = addable.Id, UnitPrice = 100, IsActive = true),
      new PricebookEntry(Pricebook2Id = standardPricebookId, Product2Id = noSellingModel.Id, UnitPrice = 50, IsActive = true)
    };

    ProductSellingModel sellingModel = new ProductSellingModel(Name = 'Test One-Time');
    insert sellingModel;
    insert new ProductSellingModelOption(Product2Id = addable.Id, ProductSellingModelId = sellingModel.Id, IsDefault = true);
    // NoSellingModel deliberately gets none.

    insert new Quote(Name = 'Test Quote', Pricebook2Id = standardPricebookId);
  }

  @IsTest
  static void testGetAddableProductRefs_ResolvesFullRefsForAddableCode() {
    Id transactionId = [SELECT Id FROM Quote LIMIT 1].Id;

    Test.startTest();
    Map<String, Map<String, String>> refs = ProductConfigProvider.getAddableProductRefs(new List<String>{ 'TEST-ADDABLE', 'TEST-NO-PSM', 'TEST-DOES-NOT-EXIST' }, transactionId);
    Test.stopTest();

    System.assertEquals(true, refs.containsKey('TEST-ADDABLE'));
    Map<String, String> addableRefs = refs.get('TEST-ADDABLE');
    System.assertNotEquals(null, addableRefs.get('productId'));
    System.assertNotEquals(null, addableRefs.get('pricebookEntryId'));
    System.assertNotEquals(null, addableRefs.get('productSellingModelId'));

    // No ProductSellingModelOption means omitted, not an error.
    System.assertEquals(false, refs.containsKey('TEST-NO-PSM'));
    // An unknown code is also simply omitted.
    System.assertEquals(false, refs.containsKey('TEST-DOES-NOT-EXIST'));
  }

  @IsTest
  static void testGetAddableProductRefs_EmptyInputs_ReturnsEmptyMap() {
    Id transactionId = [SELECT Id FROM Quote LIMIT 1].Id;

    System.assertEquals(0, ProductConfigProvider.getAddableProductRefs(new List<String>(), transactionId).size());
    System.assertEquals(0, ProductConfigProvider.getAddableProductRefs(null, transactionId).size());
    System.assertEquals(0, ProductConfigProvider.getAddableProductRefs(new List<String>{ 'TEST-ADDABLE' }, null).size());
  }

  @IsTest
  static void testGetAddableProductRefs_TransactionWithNoPricebook_ReturnsEmptyMap() {
    Quote noPricebookQuote = new Quote(Name = 'No Pricebook Quote');
    insert noPricebookQuote;

    Map<String, Map<String, String>> refs = ProductConfigProvider.getAddableProductRefs(new List<String>{ 'TEST-ADDABLE' }, noPricebookQuote.Id);

    System.assertEquals(0, refs.size());
  }
}
