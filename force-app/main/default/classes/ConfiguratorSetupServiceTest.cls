// Developed by Aadhar Agarwal
// Unit tests for ConfiguratorSetupService.

@IsTest
private class ConfiguratorSetupServiceTest {
  private static final Set<String> VALID_STATUSES = new Set<String>{ 'done', 'action', 'manual', 'confirmed' };

  @IsTest
  static void testGetSetupSteps_ReturnsEveryStepFullyPopulated() {
    Test.startTest();
    List<ConfiguratorSetupService.SetupStep> steps = ConfiguratorSetupService.getSetupSteps();
    Test.stopTest();

    System.assertEquals(12, steps.size(), 'Expected the full checklist');

    Set<String> keys = new Set<String>();
    for (Integer i = 0; i < steps.size(); i++) {
      ConfiguratorSetupService.SetupStep step = steps[i];
      System.assertEquals(i + 1, step.position, 'Steps must be numbered in order');
      System.assertNotEquals(null, step.walkthrough, 'walkthrough must be a list, never null');
      for (ConfiguratorSetupService.Instruction item : step.walkthrough) {
        System.assert(String.isNotBlank(item.text), 'Every instruction needs text');
        System.assert(item.text.indexOf(' > ') < 0 && (item.path == null || item.path.indexOf(' > ') < 0), 'Instructions use " / " paths, never " > ": ' + item.text);
      }
      System.assert(String.isNotBlank(step.key), 'Every step needs a key');
      System.assert(String.isNotBlank(step.title), 'Every step needs a title');
      System.assert(String.isNotBlank(step.why), 'Every step must explain why it matters');
      System.assert(String.isNotBlank(step.detail), 'Every step must report a detail line');
      System.assert(VALID_STATUSES.contains(step.status), 'Unexpected status: ' + step.status);
      System.assert(step.setupPath != null && step.setupPath.startsWith('/lightning/'), 'Setup link must be a relative Lightning path: ' + step.setupPath);
      System.assert(String.isNotBlank(step.setupLabel), 'Every step needs a link label');
      System.assert(String.isNotBlank(step.quickFind), 'Every step needs a Quick Find hint');
      keys.add(step.key);
    }

    System.assertEquals(12, keys.size(), 'Step keys must be unique');
    System.assert(keys.contains('licences'), 'Missing the permission set licence step');
    System.assert(keys.contains('permissionSet'), 'Missing the permission set step');
    System.assert(keys.contains('adminSetting'), 'Missing the admin setting step');
    System.assert(keys.contains('flowRegistration'), 'Missing the flow registration step');
    System.assert(keys.contains('decisionTable'), 'Missing the decision table step');
    System.assert(keys.contains('documentBuilder'), 'Missing the document builder step');
  }

  @IsTest
  static void testGetSetupSteps_OnlyAutomatableStepsOfferAnAction() {
    List<ConfiguratorSetupService.SetupStep> steps = ConfiguratorSetupService.getSetupSteps();

    Set<String> automatable = new Set<String>{ 'licences', 'permissionSet', 'adminSetting', 'flowRegistration', 'documentBuilder' };
    for (ConfiguratorSetupService.SetupStep step : steps) {
      if (step.actionLabel != null) {
        System.assert(automatable.contains(step.key), step.key + ' offers an action but nothing automates it');
        System.assertEquals('action', step.status, 'An action is only offered while the step is outstanding');
      }
      if (!automatable.contains(step.key)) {
        System.assertNotEquals('action', step.status, step.key + ' cannot be actioned from the page, so it must not claim to be');
      }
    }
  }

  @IsTest
  static void testAdminSettingStep_ReportsTheStoredValueOnceSet() {
    ConfiguratorSetupService.saveAdminSettings('https://example.my.site.com', 45);

    ConfiguratorSetupService.SetupStep step = stepFor('adminSetting');
    System.assertEquals('done', step.status, 'A stored base URL should satisfy the step');
    System.assert(step.detail.contains('https://example.my.site.com'), 'The detail should quote the stored URL: ' + step.detail);
    System.assert(step.detail.contains('45'), 'The detail should quote the stored expiry: ' + step.detail);
  }

  @IsTest
  static void testSaveAdminSettings_StoresAndThenUpdatesTheOrgDefault() {
    Test.startTest();
    String first = ConfiguratorSetupService.saveAdminSettings('  https://first.my.site.com  ', 10);
    String second = ConfiguratorSetupService.saveAdminSettings('https://second.my.site.com', 20);
    Test.stopTest();

    System.assertEquals('Saved.', first);
    System.assertEquals('Saved.', second);

    Configurator_Admin__c stored = Configurator_Admin__c.getOrgDefaults();
    System.assertEquals('https://second.my.site.com', stored.Showroom_Base_URL__c, 'The second save must update, not insert a duplicate');
    System.assertEquals(20, stored.Showroom_Link_Expiry_Days__c);
    System.assertEquals(1, [SELECT COUNT() FROM Configurator_Admin__c], 'Saving twice must not create a second organisation default');
  }

  @IsTest
  static void testSaveAdminSettings_KeepsStoredExpiryWhenNoneSupplied() {
    ConfiguratorSetupService.saveAdminSettings('https://example.my.site.com', 30);
    ConfiguratorSetupService.saveAdminSettings('https://changed.my.site.com', null);

    Configurator_Admin__c stored = Configurator_Admin__c.getOrgDefaults();
    System.assertEquals('https://changed.my.site.com', stored.Showroom_Base_URL__c);
    System.assertEquals(30, stored.Showroom_Link_Expiry_Days__c, 'A null expiry must leave the stored value alone');
  }

  @IsTest
  static void testSaveAdminSettings_RejectsABlankBaseUrl() {
    Boolean threw = false;
    try {
      ConfiguratorSetupService.saveAdminSettings('   ', 30);
    } catch (AuraHandledException e) {
      threw = true;
    }
    System.assert(threw, 'A blank base URL must be refused rather than stored');
  }

  // ApplyAccess writes only setup objects.
  @IsTest
  static void testApplyAccess_IsIdempotent() {
    Test.startTest();
    String first = ConfiguratorSetupService.applyAccess();
    String second = ConfiguratorSetupService.applyAccess();
    Test.stopTest();

    System.assert(String.isNotBlank(first), 'applyAccess must report what it did');
    System.assertEquals('Everything was already assigned to you.', second, 'A second call must find nothing left to assign');

    PermissionSet configuratorUser = [SELECT Id FROM PermissionSet WHERE Name = 'Configurator_User' LIMIT 1];
    System.assertEquals(
      1,
      [SELECT COUNT() FROM PermissionSetAssignment WHERE AssigneeId = :UserInfo.getUserId() AND PermissionSetId = :configuratorUser.Id],
      'The permission set must be assigned exactly once'
    );
  }

  @IsTest
  static void testAccessSteps_ReportDoneOnceAssigned() {
    ConfiguratorSetupService.applyAccess();

    ConfiguratorSetupService.SetupStep permissionSet = stepFor('permissionSet');
    System.assertEquals('done', permissionSet.status, 'The permission set step should settle once assigned');
    System.assertEquals(null, permissionSet.actionLabel, 'A completed step must not still offer its action');
  }

  private class LimitsMock implements HttpCalloutMock {
    private Integer statusCode;
    private LimitsMock(Integer statusCode) {
      this.statusCode = statusCode;
    }
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(statusCode);
      res.setBody(statusCode == 200 ? '{"DailyApiRequests":{"Max":1}}' : '[{"errorCode":"INVALID_SESSION_ID"}]');
      return res;
    }
  }

  @IsTest
  static void testTestCallout_SuccessConfirmsTheCredentialStep() {
    Test.setMock(HttpCalloutMock.class, new LimitsMock(200));
    Test.startTest();
    String outcome = ConfiguratorSetupService.testCallout();
    Test.stopTest();

    System.assert(outcome.contains('succeeded'), outcome);
    System.assertEquals('confirmed', stepFor('namedCredential').status, 'A working callout must confirm the credential step');
  }

  @IsTest
  static void testTestCallout_FailureSurfacesTheStatusAndLeavesTheStepOpen() {
    Test.setMock(HttpCalloutMock.class, new LimitsMock(401));
    Boolean threw = false;
    try {
      ConfiguratorSetupService.testCallout();
    } catch (AuraHandledException e) {
      threw = true;
    }
    System.assert(threw, 'A non-200 answer must be reported, not swallowed');
    System.assertEquals('manual', stepFor('namedCredential').status, 'A failed callout must not confirm the step');
  }

  private class FlexiPageMock implements HttpCalloutMock {
    private Integer statusCode;
    private String body;
    private FlexiPageMock(Integer statusCode, String body) {
      this.statusCode = statusCode;
      this.body = body;
    }
    public HttpResponse respond(HttpRequest req) {
      System.assert(req.getBody().contains('"FullName":"Mosaic_Quote"'), 'The template must be created under its fixed API name');
      System.assert(!req.getBody().contains('__NS__'), 'The component namespace placeholder must be filled in');
      HttpResponse res = new HttpResponse();
      res.setStatusCode(statusCode);
      res.setBody(body);
      return res;
    }
  }

  @IsTest
  static void testCreateQuoteDocumentTemplate_CreatedConfirmsTheStep() {
    Test.setMock(HttpCalloutMock.class, new FlexiPageMock(201, '{"id":"0M0000000000001","success":true}'));
    Test.startTest();
    String outcome = ConfiguratorSetupService.createQuoteDocumentTemplate();
    Test.stopTest();

    System.assert(outcome.contains('created'), outcome);
    System.assertEquals('confirmed', stepFor('documentTemplate').status, 'A created template must confirm the step');
  }

  @IsTest
  static void testCreateQuoteDocumentTemplate_DuplicateCountsAsDone() {
    Test.setMock(HttpCalloutMock.class, new FlexiPageMock(400, '[{"errorCode":"DUPLICATE_DEVELOPER_NAME","message":"in use"}]'));
    String outcome = ConfiguratorSetupService.createQuoteDocumentTemplate();

    System.assert(outcome.contains('already exists'), outcome);
    System.assertEquals('confirmed', stepFor('documentTemplate').status, 'An existing template must confirm the step');
  }

  @IsTest
  static void testCreateQuoteDocumentTemplate_OtherFailureIsReported() {
    Test.setMock(HttpCalloutMock.class, new FlexiPageMock(400, '[{"errorCode":"FIELD_INTEGRITY_EXCEPTION","message":"bad"}]'));
    Boolean threw = false;
    try {
      ConfiguratorSetupService.createQuoteDocumentTemplate();
    } catch (AuraHandledException e) {
      threw = true;
    }
    System.assert(threw, 'A failed create must be reported, not swallowed');
    System.assertEquals('manual', stepFor('documentTemplate').status, 'A failed create must not confirm the step');
  }

  private static ConfiguratorSetupService.SetupStep stepFor(String key) {
    for (ConfiguratorSetupService.SetupStep step : ConfiguratorSetupService.getSetupSteps()) {
      if (step.key == key) {
        return step;
      }
    }
    System.assert(false, 'No step found for key ' + key);
    return null;
  }
}
