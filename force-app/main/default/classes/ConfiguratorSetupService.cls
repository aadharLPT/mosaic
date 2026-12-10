// Developed by Aadhar Agarwal
// Backs the setup guide page by checking each post-install step and automating the ones it can.

public with sharing class ConfiguratorSetupService {
  private static final String STATUS_DONE = 'done';
  private static final String STATUS_ACTION = 'action';
  private static final String STATUS_MANUAL = 'manual';
  private static final String STATUS_CONFIRMED = 'confirmed';

  private static final Set<String> REQUIRED_LICENCES = new Set<String>{ 'IndustriesConfiguratorPsl', 'RevenueLifecycleManagementUserPsl' };
  private static final String PERMISSION_SET = 'Configurator_User';
  private static final String CALLOUT_CREDENTIAL = 'Self_Org_API';
  // RCA validates FlowIdentifier against FlowDefinitionView.ApiName.
  private static final String CONFIGURATOR_FLOW_API_NAME = 'X3D_Configurator_Product_Config';
  // API names the packaged flow shipped under before; a registration record still naming one is repointed, not duplicated.
  private static final Set<String> LEGACY_FLOW_API_NAMES = new Set<String>{ 'X3D_Configurator_Product_Config_Clone' };
  private static final String DOCUMENT_BUILDER_PERMSET = 'DocumentBuilderUser';
  private static final String DOCUMENT_TEMPLATE_RESOURCE = 'quoteDocumentTemplate';
  private static final String DOCUMENT_TEMPLATE_API_NAME = 'Mosaic_Quote';
  private static final String DOCUMENT_TEMPLATE_LABEL = 'Mosaic Quote';
  private static final String TOOLING_FLEXIPAGE_PATH = '/services/data/v66.0/tooling/sobjects/FlexiPage';

  // One row of the checklist.
  public class SetupStep {
    @AuraEnabled
    public String key;
    @AuraEnabled
    public Integer position;
    @AuraEnabled
    public String title;
    @AuraEnabled
    public String why;
    @AuraEnabled
    public String status;
    @AuraEnabled
    public String detail;
    @AuraEnabled
    public String setupPath;
    @AuraEnabled
    public String setupLabel;
    @AuraEnabled
    public String quickFind;
    @AuraEnabled
    public String actionLabel;
    // Ordered click-by-click instructions, one entry per action, rendered as a numbered list.
    @AuraEnabled
    public List<Instruction> walkthrough;

    private SetupStep(Integer position, String key, String title, String why) {
      this.position = position;
      this.key = key;
      this.title = title;
      this.why = why;
      this.status = STATUS_MANUAL;
      this.walkthrough = new List<Instruction>();
    }

    // Adds one instruction.
    private void tell(String path, String text) {
      Instruction item = new Instruction();
      item.path = path;
      item.text = text;
      this.walkthrough.add(item);
    }
  }

  // One numbered instruction: the Setup location as a breadcrumb, and the action to take there in plain words.
  public class Instruction {
    @AuraEnabled
    public String path;
    @AuraEnabled
    public String text;
  }

  // Reads the whole checklist.
  @AuraEnabled
  public static List<SetupStep> getSetupSteps() {
    // One list, in dependency order: each step only needs the ones above it.
    List<SetupStep> steps = new List<SetupStep>();
    steps.add(buildLicenceStep(1));
    steps.add(buildPermissionSetStep(2));
    steps.add(buildNamedCredentialStep(3));
    steps.add(buildEmailStep(4));
    steps.add(buildExperienceSiteStep(5));
    steps.add(buildAdminSettingStep(6));
    steps.add(buildFlowRegistrationStep(7));
    steps.add(buildProductDataStep(8));
    steps.add(buildDecisionTableStep(9));
    steps.add(buildQuoteLayoutStep(10));
    steps.add(buildDocumentBuilderStep(11));
    steps.add(buildDocumentTemplateStep(12));

    Set<String> confirmed = getCompletedManualSteps();
    for (SetupStep step : steps) {
      if (step.status == STATUS_MANUAL && confirmed.contains(step.key)) {
        step.status = STATUS_CONFIRMED;
      }
    }
    return steps;
  }

  // Reads the admin's self-reported set of manual steps, for steps Apex cannot verify on its own.
  private static Set<String> getCompletedManualSteps() {
    Configurator_Admin__c settings = Configurator_Admin__c.getOrgDefaults();
    String stored = settings == null ? null : settings.Completed_Manual_Steps__c;
    Set<String> keys = new Set<String>();
    if (String.isNotBlank(stored)) {
      for (String key : stored.split(',')) {
        if (String.isNotBlank(key)) {
          keys.add(key.trim());
        }
      }
    }
    return keys;
  }

  // Records or clears an admin's self-confirmation that a manual step is done.
  @AuraEnabled
  public static String setManualStepComplete(String stepKey, Boolean completed) {
    Set<String> keys = getCompletedManualSteps();
    if (completed) {
      keys.add(stepKey);
    } else {
      keys.remove(stepKey);
    }
    Configurator_Admin__c existing = Configurator_Admin__c.getOrgDefaults();
    Configurator_Admin__c settings = new Configurator_Admin__c();
    if (existing != null && existing.Id != null) {
      settings.Id = existing.Id;
    }
    settings.SetupOwnerId = UserInfo.getOrganizationId();
    settings.Completed_Manual_Steps__c = keys.isEmpty() ? null : String.join(new List<String>(keys), ',');
    upsert settings;
    return completed ? 'Marked complete.' : 'Unmarked.';
  }

  private static SetupStep buildLicenceStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'licences',
      'Assign the Revenue Cloud permission set licences',
      'Without these the next step fails, because the Configurator User permission set carries the Product Configurator API User permission and a licence has to allow it.'
    );
    step.setupPath = '/lightning/setup/ManageUsers/home';
    step.setupLabel = 'Users';
    step.quickFind = 'Users, then open a user and edit Permission Set License Assignments';

    Set<String> available = new Set<String>();
    Map<Id, String> licenceNames = new Map<Id, String>();
    for (PermissionSetLicense licence : [SELECT Id, DeveloperName FROM PermissionSetLicense WHERE DeveloperName IN :REQUIRED_LICENCES]) {
      available.add(licence.DeveloperName);
      licenceNames.put(licence.Id, licence.DeveloperName);
    }
    Set<String> assigned = new Set<String>();
    for (PermissionSetLicenseAssign row : [
      SELECT PermissionSetLicenseId
      FROM PermissionSetLicenseAssign
      WHERE AssigneeId = :UserInfo.getUserId() AND PermissionSetLicenseId IN :licenceNames.keySet()
    ]) {
      assigned.add(licenceNames.get(row.PermissionSetLicenseId));
    }

    if (available.isEmpty()) {
      step.detail = 'Neither licence exists in this org. Revenue Cloud may not be provisioned here.';
      return step;
    }
    Set<String> missing = new Set<String>(available);
    missing.removeAll(assigned);
    if (missing.isEmpty()) {
      step.status = STATUS_DONE;
      step.detail = 'Assigned to you: ' + String.join(new List<String>(assigned), ', ');
      return step;
    }
    step.status = STATUS_ACTION;
    step.actionLabel = 'Assign to me';
    step.detail = 'Not yet assigned to you: ' + String.join(new List<String>(missing), ', ');
    return step;
  }

  private static SetupStep buildPermissionSetStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'permissionSet',
      'Assign the Configurator User permission set',
      'A metadata deploy grants no field level security. Without this the configuration fields are invisible even to an administrator.'
    );
    step.setupPath = '/lightning/setup/PermSets/home';
    step.setupLabel = 'Permission Sets';
    step.quickFind = 'Permission Sets';

    List<PermissionSet> sets = [SELECT Id FROM PermissionSet WHERE Name = :PERMISSION_SET LIMIT 1];
    if (sets.isEmpty()) {
      step.detail = 'The ' + PERMISSION_SET + ' permission set was not found. Check that the package installed completely.';
      return step;
    }
    Integer assigned = [SELECT COUNT() FROM PermissionSetAssignment WHERE AssigneeId = :UserInfo.getUserId() AND PermissionSetId = :sets[0].Id];
    if (assigned > 0) {
      step.status = STATUS_DONE;
      step.detail = 'Assigned to you.';
      return step;
    }
    step.status = STATUS_ACTION;
    step.actionLabel = 'Assign to me';
    step.detail = 'Not assigned to you yet. Assign it to every user who will open the configurator.';
    return step;
  }

  private static SetupStep buildAdminSettingStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'adminSetting',
      'Set the showroom base URL and link expiry',
      'Custom setting records never travel in a package. The site domain differs in every org, so a generated showroom link is wrong until this is set.'
    );
    step.setupPath = '/lightning/setup/CustomSettings/home';
    step.setupLabel = 'Custom Settings';
    step.quickFind = 'Custom Settings';

    Configurator_Admin__c settings = Configurator_Admin__c.getOrgDefaults();
    String baseUrl = settings == null ? null : settings.Showroom_Base_URL__c;
    if (String.isNotBlank(baseUrl)) {
      step.status = STATUS_DONE;
      step.detail = 'Base URL: ' + baseUrl + (settings.Showroom_Link_Expiry_Days__c == null ? '' : '  |  Expiry: ' + settings.Showroom_Link_Expiry_Days__c.format() + ' days');
      return step;
    }
    step.status = STATUS_ACTION;
    step.actionLabel = 'Set values';
    step.detail = 'No organisation default is set yet. Until it is, generated links fall back to the org domain and do not open.';
    step.tell(
      '',
      'Base URL: the site address from step 5, without the /showroom on the end and with no trailing slash. Example: https://yourcompany.my.site.com. The /showroom part is added automatically.'
    );
    step.tell('', 'Link expiry: how many days a customer link stays open. 30 is a sensible default.');
    step.tell('', 'Press Save.');
    return step;
  }

  private static SetupStep buildNamedCredentialStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'namedCredential',
      'Finish the callout credentials',
      'The configurator calls the Product Configurator APIs through a Named Credential. Client secrets are encrypted at rest and can never be packaged, so this is always finished by hand.'
    );
    step.setupPath = '/lightning/setup/NamedCredential/home';
    step.setupLabel = 'Named Credentials';
    step.quickFind = 'Named Credentials';

    step.tell('Setup / My Domain', 'Copy the Current My Domain URL. It looks like https://yourcompany.my.salesforce.com and is pasted in the next two items.');
    step.tell('Setup / Named Credentials / External Credentials / Self Org API / Edit', 'Identity Provider URL: your My Domain URL followed by /services/oauth2/token. Save.');
    step.tell('Setup / Named Credentials / Named Credentials / Self Org API / Edit', 'URL: your My Domain URL, with no trailing slash. Save.');
    step.tell(
      'Setup / External Client App Manager / New External Client App',
      'Fill in a name and contact email. Tick Enable OAuth. Callback URL: your My Domain URL (unused by this flow, but required). OAuth Scopes: add "Manage user data via APIs (api)". Under Flow Enablement tick Enable Client Credentials Flow. Create.'
    );
    step.tell(
      'The new app / Policies / Edit',
      'Under OAuth Policies tick Enable Client Credentials Flow, and in Run As pick a user who holds the Configurator User permission set - yourself is fine. Save. This is the item behind the error "no client credentials user enabled".'
    );
    step.tell(
      'The new app / Settings / OAuth Settings / Consumer Key and Secret',
      'Press Manage Consumer Details (it may ask for a verification code) and copy the Consumer Key and the Consumer Secret.'
    );
    step.tell(
      'Setup / Named Credentials / External Credentials / Self Org API / Principals / Self_Org_API_Principal / Edit',
      'Client ID: the Consumer Key. Client Secret: the Consumer Secret. Save. Authentication Status should now read Configured.'
    );
    step.tell(
      'Same page / Permission Set Mappings',
      'Configurator User should be listed - the package grants this principal through it. If it is missing, press New and add Configurator User with Self_Org_API_Principal.'
    );
    step.tell('', 'Press Test callout below. Green means every item above is right; red names what is still wrong.');
    step.tell(
      '',
      'Still "no client credentials user enabled" after item 5? Confirm items 2 and 3 carry this org\'s domain, wait five minutes (policy changes are cached), save the principal again, and test once more.'
    );

    // DeveloperName is stored unqualified even for a managed credential; the namespace sits in its own column.
    Integer found = [SELECT COUNT() FROM NamedCredential WHERE DeveloperName = :CALLOUT_CREDENTIAL];
    String installedName = ConfiguratorApiService.calloutCredentialName();
    if (found > 0) {
      step.detail = 'Named Credential ' + installedName + ' is installed. The parts below cannot be packaged and are done once, by hand.';
      return step;
    }
    step.detail = 'Named Credential ' + installedName + ' was not found - check the package installed completely. Once it exists:';
    return step;
  }

  private static SetupStep buildEmailStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'orgWideEmail',
      'Verify an organisation wide email address',
      'Showroom passcodes are sent from it. Without one they send from the site guest user, whose address no mail domain will authenticate, so the code silently never arrives.'
    );
    step.setupPath = '/lightning/setup/OrgWideEmailAddresses/home';
    step.setupLabel = 'Organisation-Wide Addresses';
    step.quickFind = 'Organization-Wide Addresses';

    List<OrgWideEmailAddress> usable = [SELECT Address FROM OrgWideEmailAddress WHERE IsAllowAllProfiles = TRUE AND IsVerified = TRUE LIMIT 1];
    if (!usable.isEmpty()) {
      step.status = STATUS_DONE;
      step.detail = 'Using ' + usable[0].Address;
      return step;
    }
    Integer existing = [SELECT COUNT() FROM OrgWideEmailAddress];
    step.detail = existing == 0
      ? 'None exists yet. This step turns green on its own once an address is verified.'
      : 'An address exists but is not both verified and set to Allow All Profiles. An unverified address fails the send outright, which is worse than none.';
    step.tell(
      'Setup / Organization-Wide Addresses / User Selectable Organization-Wide Email Addresses / Add',
      'Display Name: your company name. Email Address: a real mailbox you can open.'
    );
    step.tell('', 'Tick "Allow All Profiles to Use this From Address". Save.');
    step.tell('', 'Open that mailbox and click the verification link Salesforce sent, then press Re-check here.');
    return step;
  }

  private static SetupStep buildExperienceSiteStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'experienceSite',
      'Publish the Virtual Showroom site',
      'Guests open the showroom with no login. The site, its guest user, and the guest permission set assignment are all created by hand, and the site must be republished after any component change.'
    );
    step.setupPath = '/lightning/setup/SetupNetworks/home';
    step.setupLabel = 'All Sites';
    step.quickFind = 'Digital Experiences';

    step.tell('Setup / Digital Experiences / Settings', 'If Enable Digital Experiences is unticked, tick it, choose a domain name and save.');
    step.tell('Setup / Digital Experiences / All Sites / New', 'Choose Build Your Own (LWR) and press Get Started. Name: Virtual Showroom. URL suffix: exactly showroom. Create.');
    step.tell('Experience Builder / Home page / Components', 'Drag Virtual Showroom onto the page and delete every other component already on it.');
    step.tell('Experience Builder / Settings / General / Public Access', 'Tick "Guest users can see and interact with the site without logging in".');
    step.tell(
      'Same page / Guest User Profile / Virtual Showroom Profile / View Users / Virtual Showroom Site Guest User / Permission Set Assignments / Edit Assignments',
      'Move Virtual Showroom Guest to Enabled. Save.'
    );
    step.tell(
      'Experience Builder / Publish',
      'The dialog shows the site address, for example https://yourcompany.my.site.com/showroom - keep it, step 6 needs the part before /showroom. Press Publish and wait for the confirmation email.'
    );
    step.tell('Setup / All Sites / Workspaces / Administration / Settings', 'If the status is not Active yet, press Activate and confirm. The status then reads Active.');
    step.tell('', 'Republish after any future upgrade of this package - a deploy alone never reaches a published site.');

    List<Network> networks = [SELECT Name, Status FROM Network ORDER BY Name];
    if (networks.isEmpty()) {
      step.detail = 'No Experience site exists in this org yet.';
      return step;
    }
    List<String> summary = new List<String>();
    Boolean anyLive = false;
    for (Network network : networks) {
      summary.add(network.Name + ' (' + network.Status + ')');
      if (network.Status == 'Live') {
        anyLive = true;
      }
    }
    step.detail = (anyLive ? 'Live sites found: ' : 'A site exists but none is Live yet - Publish (item 6) is the part still outstanding: ') + String.join(summary, ', ') + '.';
    return step;
  }

  private static SetupStep buildFlowRegistrationStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'flowRegistration',
      'Register the packaged configurator flow',
      'RCA needs a Product Configuration Flow record pointing at the packaged flow before any product can be assigned to it. The record is data, not metadata, so it cannot ship - but its one required value is the flow\'s API name, which is fixed, so the page creates it for you.'
    );
    step.setupPath = '/lightning/o/ProductConfigurationFlow/list';
    step.setupLabel = 'Product Configuration Flows';
    step.quickFind = 'App Launcher, search Product Configuration Flows';

    String flowApiName = CONFIGURATOR_FLOW_API_NAME;
    List<ProductConfigurationFlow> flows = [SELECT Id, Status FROM ProductConfigurationFlow WHERE FlowIdentifier = :flowApiName LIMIT 1];
    if (flows.isEmpty()) {
      step.status = STATUS_ACTION;
      step.actionLabel = 'Register';
      Set<String> legacyNames = LEGACY_FLOW_API_NAMES;
      Integer legacy = [SELECT COUNT() FROM ProductConfigurationFlow WHERE FlowIdentifier IN :legacyNames];
      step.detail = legacy > 0
        ? 'A registration from an earlier package version still points at the flow\'s old API name. Press Register - it repoints that record, so every product already assigned to it keeps working.'
        : 'No record points at ' + flowApiName + ' yet. Press Register - it creates the record with Status Active.';
      return step;
    }
    if (flows[0].Status == 'Active') {
      step.status = STATUS_DONE;
      step.detail = 'Registered and Active.';
      return step;
    }
    step.status = STATUS_ACTION;
    step.actionLabel = 'Activate';
    step.detail = 'A record exists but Status is ' + flows[0].Status + ', not Active. A product cannot be assigned to this flow until that is fixed.';
    return step;
  }

  private static SetupStep buildProductDataStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'productData',
      'Load the demo product data',
      'Products, component groups, attributes and price book entries are records on standard objects, not metadata, so no package can carry them. The button below creates the packaged Medical Cart demo product and assigns it to the registered flow, running through the callout credentials.'
    );
    step.setupPath = '/lightning/setup/ObjectManager/Product2/Details/view';
    step.setupLabel = 'Product object';
    step.quickFind = 'Object Manager';

    Integer assignments = [SELECT COUNT() FROM ProductConfigFlowAssignment];
    Integer assets = [SELECT COUNT() FROM Configurator_Asset__mdt];
    if (assignments > 0) {
      step.status = STATUS_DONE;
      step.detail = assignments + ' configurator flow assignment(s) found, and ' + assets + ' configurator asset record(s) are installed.';
      return step;
    }
    step.detail = 'No product is wired to a configurator flow yet. ' + assets + ' configurator asset record(s) are installed and waiting for their product data.';
    step.tell('', 'Press Load Demo Product Data. Each script ticks off as it finishes; it takes about half a minute.');
    step.tell('', 'If a script fails, its message says why. Fix that and press the button again - every script is safe to re-run.');
    step.tell('', 'Then do step 9, the pricing sync, or the product will not configure yet.');
    return step;
  }

  private static SetupStep buildDecisionTableStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'decisionTable',
      'Sync the pricing data after loading products',
      'Every newly created product needs this before it will configure or price. There is no API for it, so it cannot be automated or detected from here.'
    );
    step.setupPath = '/lightning/setup/CorePricingSetup/home';
    step.setupLabel = 'Salesforce Pricing Setup';
    step.quickFind = 'Salesforce Pricing Setup';
    step.detail = 'Do this once after Load Demo Product Data, and again whenever products are added or changed. Until it runs, Configure answers with a message about product and price information.';
    step.tell(
      'Setup / Feature Settings / Salesforce Pricing / Salesforce Pricing Setup / Sync Pricing Data',
      'Press Sync. It refreshes every pricing decision table at once. Wait a few minutes.'
    );
    step.tell(
      'Setup / Decision Tables / Price Book Entry Decision Table',
      'Only if your org has no Sync button: press Refresh here instead - it does the same job for that one table.'
    );
    step.tell('', 'Press Mark as complete here.');
    return step;
  }

  private static SetupStep buildQuoteLayoutStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'quoteLayout',
      'Add the fields and action to the Quote, Quote Line Item and Order Product layouts',
      'A packaged field or action is not placed on any layout automatically, so it stays invisible until an administrator adds it. Quote Line Item and Order Product layouts are deliberately NOT packaged at all - a package that owns a layout on a standard object can fail to uninstall cleanly, so only the fields ship and the three-field layout edit on those two objects is always done by hand.'
    );
    step.setupPath = '/lightning/setup/ObjectManager/Quote/PageLayouts/view';
    step.setupLabel = 'Quote page layouts';
    step.quickFind = 'Object Manager';
    step.detail = 'Three layouts, each edited once. Field API names if you need to search: Configured_SKU__c, Configuration_Payload__c, Configuration_Snapshot_Id__c.';
    step.tell(
      'Setup / Object Manager / Quote / Page Layouts / the layout in use',
      'In the palette choose Mobile & Lightning Actions and drag Create Showroom Link into the Salesforce Mobile and Lightning Experience Actions section. If that section still shows the defaults, click its wrench first.'
    );
    step.tell(
      'Same layout',
      'Choose Related Lists in the palette and drag Files onto the page. If you use the classic Quote Template, also drag in the field Saved Configuration. Save.'
    );
    step.tell(
      'Setup / Object Manager / Quote Line Item / Page Layouts / the layout in use',
      'Choose Fields, drag a new Section onto the page named 3D Configuration, then drag Configured SKU, Configuration Payload and Configuration Snapshot Id into it. Save.'
    );
    step.tell('Setup / Object Manager / Order Product / Page Layouts / the layout in use', 'The same three fields, the same way. Save.');
    step.tell('', 'Press Mark as complete here.');
    return step;
  }

  private static SetupStep buildDocumentBuilderStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'documentBuilder',
      'Unlock Document Builder for yourself',
      'The permission set that unlocks the Generate PDF Document button is not packaged, and DocGenUser or DocGenDesigner alone do not unlock it.'
    );
    step.setupPath = '/lightning/setup/PermSets/home';
    step.setupLabel = 'Permission Sets';
    step.quickFind = 'Permission Sets';

    List<PermissionSet> sets = [SELECT Id FROM PermissionSet WHERE Name = :DOCUMENT_BUILDER_PERMSET LIMIT 1];
    if (sets.isEmpty()) {
      step.detail = 'The ' + DOCUMENT_BUILDER_PERMSET + ' permission set was not found, so Document Builder is probably not enabled here yet.';
      step.tell(
        'Setup / Feature Settings / Revenue Cloud / Document Builder',
        'Turn it on, then press Re-check here. DocGenUser and DocGenDesigner alone do not unlock the button.'
      );
      return step;
    }
    Integer assigned = [SELECT COUNT() FROM PermissionSetAssignment WHERE AssigneeId = :UserInfo.getUserId() AND PermissionSetId = :sets[0].Id];
    if (assigned == 0) {
      step.status = STATUS_ACTION;
      step.actionLabel = 'Assign to me';
      step.detail = 'Not assigned to you yet.';
    } else {
      step.status = STATUS_DONE;
      step.detail = 'Assigned to you.';
    }
    return step;
  }

  private static SetupStep buildDocumentTemplateStep(Integer position) {
    SetupStep step = new SetupStep(
      position,
      'documentTemplate',
      'Create the quote document template',
      'Document Builder cannot generate a PDF from a template that ships inside a package, so the package carries the template as a definition and this page creates it as a template of your own. It uses the callout credentials, so finish that step first.'
    );
    step.setupPath = '/lightning/setup/DocumentBuilderRLM/home';
    step.setupLabel = 'Document Builder';
    step.quickFind = 'Document Builder';
    step.detail = 'Creates a Document Builder template named ' + DOCUMENT_TEMPLATE_LABEL + ' with the 3D drawing, the configured parts, the line table and the signature block.';
    step.tell('', 'Press Create template here.');
    step.tell(
      'Setup / Feature Settings / Revenue Cloud / Document Builder / ' + DOCUMENT_TEMPLATE_LABEL,
      'Open the menu at the end of its row, choose Edit, then Activation..., on the Org Default tab press Assign, confirm and save. Generate PDF Document always uses the org default template.'
    );
    return step;
  }

  // Assigns the required permission set licences and the permission set to the running user, in that order.
  @AuraEnabled
  public static String applyAccess() {
    List<String> done = new List<String>();
    Id userId = UserInfo.getUserId();

    Map<Id, String> licences = new Map<Id, String>();
    for (PermissionSetLicense licence : [SELECT Id, DeveloperName FROM PermissionSetLicense WHERE DeveloperName IN :REQUIRED_LICENCES]) {
      licences.put(licence.Id, licence.DeveloperName);
    }
    Set<Id> alreadyLicensed = new Set<Id>();
    for (PermissionSetLicenseAssign row : [
      SELECT PermissionSetLicenseId
      FROM PermissionSetLicenseAssign
      WHERE AssigneeId = :userId AND PermissionSetLicenseId IN :licences.keySet()
    ]) {
      alreadyLicensed.add(row.PermissionSetLicenseId);
    }
    List<PermissionSetLicenseAssign> newLicences = new List<PermissionSetLicenseAssign>();
    for (Id licenceId : licences.keySet()) {
      if (!alreadyLicensed.contains(licenceId)) {
        newLicences.add(new PermissionSetLicenseAssign(AssigneeId = userId, PermissionSetLicenseId = licenceId));
        done.add(licences.get(licenceId));
      }
    }
    if (!newLicences.isEmpty()) {
      insert newLicences;
    }

    String assignedSet = assignPermissionSetToRunningUser(PERMISSION_SET, true);
    if (assignedSet != null) {
      done.add(assignedSet);
    }

    return done.isEmpty() ? 'Everything was already assigned to you.' : 'Assigned: ' + String.join(done, ', ');
  }

  // Assigns the Document Builder permission set to the running user - needed only for the Generate PDF Document action.
  @AuraEnabled
  public static String applyDocumentBuilderAccess() {
    String assigned = assignPermissionSetToRunningUser(DOCUMENT_BUILDER_PERMSET, true);
    return assigned == null ? 'Already assigned to you.' : 'Assigned: ' + assigned;
  }

  // Registers the packaged flow with RCA.
  @AuraEnabled
  public static String applyFlowActivation() {
    String flowApiName = CONFIGURATOR_FLOW_API_NAME;
    List<ProductConfigurationFlow> flows = [SELECT Id, Status FROM ProductConfigurationFlow WHERE FlowIdentifier = :flowApiName LIMIT 1];
    if (flows.isEmpty()) {
      Set<String> legacyNames = LEGACY_FLOW_API_NAMES;
      List<ProductConfigurationFlow> legacy = [SELECT Id FROM ProductConfigurationFlow WHERE FlowIdentifier IN :legacyNames LIMIT 1];
      if (!legacy.isEmpty()) {
        legacy[0].FlowIdentifier = flowApiName;
        legacy[0].Status = 'Active';
        update legacy[0];
        return 'Repointed the existing registration at ' + flowApiName + '; its product assignments are unchanged.';
      }
      insert new ProductConfigurationFlow(FlowIdentifier = flowApiName, Status = 'Active');
      return 'Registered ' + flowApiName + ' as an Active configurator flow.';
    }
    if (flows[0].Status == 'Active') {
      return 'Already Active.';
    }
    flows[0].Status = 'Active';
    update flows[0];
    return 'Activated.';
  }

  // Assigns a permission set by name to the running user.
  private static String assignPermissionSetToRunningUser(String permissionSetName, Boolean requireExists) {
    List<PermissionSet> sets = [SELECT Id FROM PermissionSet WHERE Name = :permissionSetName LIMIT 1];
    if (sets.isEmpty()) {
      if (requireExists) {
        throw new AuraHandledException('The ' + permissionSetName + ' permission set was not found in this org.');
      }
      return null;
    }
    Id userId = UserInfo.getUserId();
    Integer assigned = [SELECT COUNT() FROM PermissionSetAssignment WHERE AssigneeId = :userId AND PermissionSetId = :sets[0].Id];
    if (assigned > 0) {
      return null;
    }
    insert new PermissionSetAssignment(AssigneeId = userId, PermissionSetId = sets[0].Id);
    return permissionSetName;
  }

  // Writes the organisation default admin setting.
  @AuraEnabled
  public static String saveAdminSettings(String baseUrl, Decimal expiryDays) {
    if (String.isBlank(baseUrl)) {
      throw new AuraHandledException('Enter the base URL of the site that hosts the showroom.');
    }
    Configurator_Admin__c existing = Configurator_Admin__c.getOrgDefaults();
    Configurator_Admin__c settings = new Configurator_Admin__c();
    if (existing != null && existing.Id != null) {
      settings.Id = existing.Id;
    }
    settings.SetupOwnerId = UserInfo.getOrganizationId();
    settings.Showroom_Base_URL__c = baseUrl.trim();
    if (expiryDays != null) {
      settings.Showroom_Link_Expiry_Days__c = expiryDays;
    }
    upsert settings;
    return 'Saved.';
  }

  // Proves the callout credentials end to end by fetching this org's REST limits through the Named Credential.
  @AuraEnabled
  public static String testCallout() {
    HttpRequest req = new HttpRequest();
    req.setEndpoint('callout:' + ConfiguratorApiService.calloutCredentialName() + '/services/data/v64.0/limits/');
    req.setMethod('GET');
    req.setTimeout(30000);
    HttpResponse res;
    try {
      res = new Http().send(req);
    } catch (Exception e) {
      throw new AuraHandledException('Callout failed: ' + e.getMessage());
    }
    if (res.getStatusCode() != 200) {
      throw new AuraHandledException('The org answered HTTP ' + res.getStatusCode() + ': ' + res.getBody().abbreviate(300));
    }
    setManualStepComplete('namedCredential', true);
    return 'Callout succeeded - the credentials work.';
  }

  // Creates the quote document template as a local Document Builder page through the Tooling API.
  @AuraEnabled
  public static String createQuoteDocumentTemplate() {
    List<StaticResource> resources = [SELECT Body FROM StaticResource WHERE Name = :DOCUMENT_TEMPLATE_RESOURCE LIMIT 1];
    if (resources.isEmpty()) {
      throw new AuraHandledException('The ' + DOCUMENT_TEMPLATE_RESOURCE + ' static resource was not found in this org.');
    }
    String ns = ConfiguratorApiService.packageNamespace();
    String metadata = resources[0].Body.toString().replace('__NS__', String.isBlank(ns) ? 'c' : ns);

    HttpRequest req = new HttpRequest();
    req.setEndpoint('callout:' + ConfiguratorApiService.calloutCredentialName() + TOOLING_FLEXIPAGE_PATH);
    req.setMethod('POST');
    req.setHeader('Content-Type', 'application/json');
    req.setBody('{"FullName":"' + DOCUMENT_TEMPLATE_API_NAME + '","Metadata":' + metadata + '}');
    req.setTimeout(60000);
    HttpResponse res;
    try {
      res = new Http().send(req);
    } catch (Exception e) {
      throw new AuraHandledException('Callout failed: ' + e.getMessage());
    }
    if (res.getStatusCode() == 201) {
      setManualStepComplete('documentTemplate', true);
      return 'Template ' + DOCUMENT_TEMPLATE_LABEL + ' created. Now activate it and assign it as the org default.';
    }
    if (res.getBody().contains('DUPLICATE_DEVELOPER_NAME')) {
      setManualStepComplete('documentTemplate', true);
      return 'Template ' + DOCUMENT_TEMPLATE_LABEL + ' already exists in this org.';
    }
    throw new AuraHandledException('The org answered HTTP ' + res.getStatusCode() + ': ' + res.getBody().abbreviate(300));
  }
}
