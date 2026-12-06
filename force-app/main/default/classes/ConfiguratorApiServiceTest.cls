// Developed by Aadhar Agarwal
// Unit tests for ConfiguratorApiService.

@IsTest
private class ConfiguratorApiServiceTest {
  // Echoes the endpoint back so a test can assert which action was actually called.
  private class EchoEndpointMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      System.assertEquals('POST', req.getMethod());
      System.assert(req.getEndpoint().startsWith('callout:' + ConfiguratorApiService.calloutCredentialName() + '/'));

      HttpResponse res = new HttpResponse();
      res.setStatusCode(201);
      res.setBody('{"success":true,"endpoint":"' + req.getEndpoint() + '"}');
      return res;
    }
  }

  private class ErrorMock implements HttpCalloutMock {
    public HttpResponse respond(HttpRequest req) {
      HttpResponse res = new HttpResponse();
      res.setStatusCode(403);
      res.setBody('[{"message":"This feature is not currently enabled","errorCode":"FUNCTIONALITY_NOT_ENABLED"}]');
      return res;
    }
  }

  @IsTest
  static void callActionRoutesEachAllowedActionToItsOwnEndpoint() {
    Test.setMock(HttpCalloutMock.class, new EchoEndpointMock());

    List<String> actions = new List<String>{ 'configure', 'load-instance', 'get-instance', 'add-nodes', 'update-nodes', 'delete-nodes', 'save-instance' };

    Test.startTest();
    for (String action : actions) {
      String result = ConfiguratorApiService.callAction(action, '{"transactionId":"0Q0000000000001AAA"}');
      System.assert(result.contains('/connect/cpq/configurator/actions/' + action), 'Expected ' + action + ' to be routed to its own endpoint, got: ' + result);
    }
    Test.stopTest();
  }

  @IsTest
  static void callActionRejectsAnActionOutsideTheAllowlist() {
    // The action is concatenated into a callout URL, so an unknown value must never reach it.
    Test.startTest();
    Boolean threw = false;
    try {
      ConfiguratorApiService.callAction('../../../something-else', '{}');
    } catch (AuraHandledException ex) {
      threw = true;
      System.assert(ex.getMessage().contains('Unsupported configurator action'));
    }
    Test.stopTest();

    System.assert(threw, 'Expected an unsupported action to be rejected before any callout');
  }

  @IsTest
  static void configureShimStillWorksAndTargetsConfigure() {
    Test.setMock(HttpCalloutMock.class, new EchoEndpointMock());

    Test.startTest();
    String result = ConfiguratorApiService.configure('{"transactionId":"0Q0000000000001AAA"}');
    Test.stopTest();

    System.assert(result.contains('"success":true'));
    System.assert(result.contains('/actions/configure'));
  }

  @IsTest
  static void callActionThrowsOnNonSuccessStatus() {
    Test.setMock(HttpCalloutMock.class, new ErrorMock());

    Test.startTest();
    Boolean threw = false;
    try {
      ConfiguratorApiService.callAction('save-instance', '{"contextId":"ctx-1"}');
    } catch (AuraHandledException ex) {
      threw = true;
      System.assert(ex.getMessage().contains('403'));
      System.assert(ex.getMessage().contains('save-instance'));
    }
    Test.stopTest();

    System.assert(threw, 'Expected AuraHandledException on non-2xx response');
  }
}
