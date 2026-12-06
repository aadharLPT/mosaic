// Developed by Aadhar Agarwal
// Loads the Medical Cart demo product data by running the packaged seed scripts through the Tooling API.

public with sharing class DemoProductSeeder {
  // Deliberately a newer API version than the package's own v64.0.
  private static final String TOOLING_PATH = '/services/data/v67.0/tooling/executeAnonymous/';
  private static final String RESOURCE_NAME = 'demoSeedScripts';
  private static final String DELIMITER = '===SEED_STEP===';

  public class SeedStepResult {
    @AuraEnabled
    public String name;
    @AuraEnabled
    public Boolean success;
    @AuraEnabled
    public String message;
  }

  // The script names, in the exact order they must run.
  @AuraEnabled
  public static List<String> getSeedStepNames() {
    List<String> names = new List<String>();
    for (String chunk : splitChunks()) {
      names.add(chunk.substringBefore('\n'));
    }
    return names;
  }

  // Runs exactly one named script and reports what happened.
  @AuraEnabled
  public static SeedStepResult runSeedStep(String stepName) {
    SeedStepResult result = new SeedStepResult();
    result.name = stepName;

    String code;
    for (String chunk : splitChunks()) {
      String name = chunk.substringBefore('\n');
      if (name == stepName) {
        code = chunk.substringAfter('\n');
        break;
      }
    }
    if (code == null) {
      result.success = false;
      result.message = 'No script named ' + stepName + ' was found in the ' + RESOURCE_NAME + ' static resource.';
      return result;
    }

    HttpRequest req = new HttpRequest();
    req.setEndpoint('callout:' + ConfiguratorApiService.calloutCredentialName() + TOOLING_PATH + '?anonymousBody=' + EncodingUtil.urlEncode(code, 'UTF-8'));
    req.setMethod('GET');
    req.setTimeout(120000);

    HttpResponse res;
    try {
      res = new Http().send(req);
    } catch (Exception e) {
      result.success = false;
      result.message = 'Callout failed: ' + e.getMessage();
      return result;
    }

    if (res.getStatusCode() != 200) {
      result.success = false;
      result.message = 'HTTP ' + res.getStatusCode() + ': ' + res.getBody();
      return result;
    }

    Map<String, Object> body = (Map<String, Object>) JSON.deserializeUntyped(res.getBody());
    Boolean compiled = (Boolean) body.get('compiled');
    Boolean success = (Boolean) body.get('success');
    result.success = compiled == true && success == true;
    if (!result.success) {
      result.message = compiled != true ? (String) body.get('compileProblem') : (String) body.get('exceptionMessage');
    } else {
      result.message = 'OK';
    }
    return result;
  }

  private static List<String> splitChunks() {
    List<StaticResource> resources = [SELECT Body FROM StaticResource WHERE Name = :RESOURCE_NAME LIMIT 1];
    if (resources.isEmpty()) {
      throw new AuraHandledException('The ' + RESOURCE_NAME + ' static resource was not found in this org.');
    }
    String all = resources[0].Body.toString();
    List<String> chunks = new List<String>();
    for (String chunk : all.split(DELIMITER)) {
      if (String.isNotBlank(chunk)) {
        chunks.add(chunk.trim());
      }
    }
    return chunks;
  }
}
