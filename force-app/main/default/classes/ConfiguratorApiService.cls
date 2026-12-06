// Developed by Aadhar Agarwal
// Calls the RCA Product Configurator Business APIs through the Self_Org_API Named Credential.

public with sharing class ConfiguratorApiService {
  private static final String CALLOUT_CREDENTIAL = 'Self_Org_API';
  private static final String ACTIONS_PATH = '/services/data/v64.0/connect/cpq/configurator/actions/';
  private static final Integer TIMEOUT_MS = 60000;

  // The action is concatenated into the callout URL, so only these values are accepted.
  private static final Set<String> ALLOWED_ACTIONS = new Set<String>{ 'configure', 'load-instance', 'get-instance', 'add-nodes', 'update-nodes', 'delete-nodes', 'save-instance' };

  private static String cachedNamespace;
  private static Boolean namespaceResolved = false;

  // This package's namespace, or null when the code is unpackaged or shipped unlocked.
  public static String packageNamespace() {
    if (!namespaceResolved) {
      namespaceResolved = true;
      List<ApexClass> self = [SELECT NamespacePrefix FROM ApexClass WHERE Name = 'ConfiguratorApiService' LIMIT 1];
      cachedNamespace = self.isEmpty() ? null : self[0].NamespacePrefix;
    }
    return cachedNamespace;
  }

  private static String cachedCredentialName;

  // The packaged Named Credential's full API name in this org: namespace-qualified in a managed install, plain otherwise.
  public static String calloutCredentialName() {
    if (cachedCredentialName == null) {
      cachedCredentialName = CALLOUT_CREDENTIAL;
      String ns = packageNamespace();
      if (String.isNotBlank(ns)) {
        for (NamedCredential nc : [SELECT NamespacePrefix FROM NamedCredential WHERE DeveloperName = :CALLOUT_CREDENTIAL]) {
          if (nc.NamespacePrefix == ns) {
            cachedCredentialName = ns + '__' + CALLOUT_CREDENTIAL;
          }
        }
      }
    }
    return cachedCredentialName;
  }

  // Calls one Business API action and returns the raw response body.
  @AuraEnabled
  public static String callAction(String action, String requestJson) {
    if (!ALLOWED_ACTIONS.contains(action)) {
      AuraHandledException badAction = new AuraHandledException('Unsupported configurator action: ' + action);
      // SetMessage is required for the text to reach the caller.
      badAction.setMessage('Unsupported configurator action: ' + action);
      throw badAction;
    }

    HttpRequest req = new HttpRequest();
    req.setEndpoint('callout:' + calloutCredentialName() + ACTIONS_PATH + action);
    req.setMethod('POST');
    req.setHeader('Content-Type', 'application/json');
    req.setBody(requestJson);
    req.setTimeout(TIMEOUT_MS);

    HttpResponse res = new Http().send(req);
    if (res.getStatusCode() < 200 || res.getStatusCode() >= 300) {
      AuraHandledException ex = new AuraHandledException(res.getBody());
      ex.setMessage('Configurator API ' + action + ' returned ' + res.getStatusCode() + ': ' + res.getBody());
      throw ex;
    }
    return res.getBody();
  }

  // Back-compat shim for the original single-action signature.
  @AuraEnabled
  public static String configure(String requestJson) {
    return callAction('configure', requestJson);
  }
}
