@IsTest
private class EmailToLeadTest {

    /** Fake Claude API that returns the given extraction as Structured Output text. */
    private class ClaudeMock implements HttpCalloutMock {
        private Integer statusCode;
        private Map<String, Object> extraction;
        public String lastRequest;

        ClaudeMock(Map<String, Object> extraction) {
            this(200, extraction);
        }

        ClaudeMock(Integer statusCode, Map<String, Object> extraction) {
            this.statusCode = statusCode;
            this.extraction = extraction;
        }

        public HttpResponse respond(HttpRequest request) {
            lastRequest = request.getBody();
            HttpResponse response = new HttpResponse();
            response.setStatusCode(statusCode);
            response.setBody(JSON.serialize(new Map<String, Object>{
                'stop_reason' => 'end_turn',
                'content' => new List<Object>{
                    new Map<String, Object>{ 'type' => 'text', 'text' => JSON.serialize(extraction) }
                }
            }));
            return response;
        }
    }

    private static Map<String, Object> annaFromGlobex() {
        return new Map<String, Object>{
            'is_sales_inquiry' => true,
            'first_name' => 'Anna',
            'last_name' => 'Kowalska',
            'company' => 'Globex',
            'email' => 'anna@globex.example',
            'phone' => '+48 22 555 0100',
            'title' => 'IT Manager',
            'product_interest' => 'Enterprise licenses',
            'quantity' => 50,
            'timeline' => 'by March',
            'summary' => 'Globex needs 50 Enterprise licenses by March.'
        };
    }

    private static Messaging.InboundEmail email(String subject, String body, String fromAddress, String fromName) {
        Messaging.InboundEmail message = new Messaging.InboundEmail();
        message.subject = subject;
        message.plainTextBody = body;
        message.fromAddress = fromAddress;
        message.fromName = fromName;
        return message;
    }

    @IsTest
    static void salesEmail_createsLead_withAuditLog() {
        ClaudeMock mock = new ClaudeMock(annaFromGlobex());
        Test.setMock(HttpCalloutMock.class, mock);

        Test.startTest();
        Messaging.InboundEmailResult result = new AiEmailToLeadHandler().handleInboundEmail(
            email('Licenses', 'Hi, I\'m Anna from Globex, we need 50 licenses by March.', 'anna@globex.example', 'Anna Kowalska'),
            new Messaging.InboundEnvelope());
        Test.stopTest();

        Assert.isTrue(result.success);
        Lead lead = [SELECT FirstName, LastName, Company, Email, Phone, Title, Description FROM Lead];
        Assert.areEqual('Anna', lead.FirstName);
        Assert.areEqual('Kowalska', lead.LastName);
        Assert.areEqual('Globex', lead.Company);
        Assert.areEqual('anna@globex.example', lead.Email);
        Assert.areEqual('IT Manager', lead.Title);
        Assert.isTrue(lead.Description.contains('Quantity: 50'));
        Assert.isTrue(lead.Description.contains('Timeline: by March'));

        Assert.isTrue([SELECT COUNT() FROM AI_Change_Log__c WHERE Record_Id__c = :lead.Id AND Action__c = 'created'] >= 6,
            'Every AI-set field should be logged');

        // The request asked for Structured Outputs with a closed schema.
        Map<String, Object> sent = (Map<String, Object>) JSON.deserializeUntyped(mock.lastRequest);
        Map<String, Object> format = (Map<String, Object>) ((Map<String, Object>) sent.get('output_config')).get('format');
        Assert.areEqual('json_schema', format.get('type'));
        Assert.areEqual(false, ((Map<String, Object>) format.get('schema')).get('additionalProperties'));
    }

    @IsTest
    static void existingLead_getsTask_noDuplicate() {
        insert new Lead(LastName = 'Kowalska', Company = 'Globex', Email = 'anna@globex.example');

        // DML before a mocked callout: the mock must be set after Test.startTest().
        Test.startTest();
        Test.setMock(HttpCalloutMock.class, new ClaudeMock(annaFromGlobex()));
        EmailLeadService.Result result = EmailLeadService.process('Follow-up', 'Any update?', 'anna@globex.example', 'Anna');
        Test.stopTest();

        Assert.areEqual('existing', result.action);
        Assert.areEqual(1, [SELECT COUNT() FROM Lead]);
        Assert.areEqual(1, [SELECT COUNT() FROM Task WHERE WhoId = :result.recordId]);
    }

    @IsTest
    static void nonSalesEmail_isIgnored() {
        Map<String, Object> spam = annaFromGlobex();
        spam.put('is_sales_inquiry', false);
        Test.setMock(HttpCalloutMock.class, new ClaudeMock(spam));

        Test.startTest();
        EmailLeadService.Result result = EmailLeadService.process('Newsletter', 'Our monthly news', 'news@example.com', null);
        Test.stopTest();

        Assert.areEqual('ignored', result.action);
        Assert.areEqual(0, [SELECT COUNT() FROM Lead]);
        Assert.areEqual(1, [SELECT COUNT() FROM AI_Change_Log__c WHERE Action__c = 'ignored']);
    }

    @IsTest
    static void invalidAiEmail_fallsBackToSender_andDefaultsAreApplied() {
        Map<String, Object> partial = annaFromGlobex();
        partial.put('email', 'not-an-email');
        partial.put('last_name', '');
        partial.put('company', '');
        Test.setMock(HttpCalloutMock.class, new ClaudeMock(partial));

        Test.startTest();
        EmailLeadService.process('Question', 'Need a quote', 'buyer@example.com', 'Jan Nowak');
        Test.stopTest();

        Lead lead = [SELECT Email, LastName, Company FROM Lead];
        Assert.areEqual('buyer@example.com', lead.Email);
        Assert.areEqual('Nowak', lead.LastName);
        Assert.areEqual('[Not provided]', lead.Company);
    }

    @IsTest
    static void buildLead_cutsLongValues_andIgnoresUnknownKeys() {
        Map<String, Object> extracted = annaFromGlobex();
        extracted.put('title', 'X'.repeat(500));
        extracted.put('annual_revenue', 999999999);

        Lead lead = EmailLeadService.buildLead(extracted, 'Subject', 'anna@globex.example', 'Anna');

        Assert.areEqual(Lead.Title.getDescribe().getLength(), lead.Title.length());
        Assert.isNull(lead.AnnualRevenue, 'Fields outside the whitelist must never be set');
    }

    @IsTest
    static void apiError_doesNotBounce_andCreatesNothing() {
        Test.setMock(HttpCalloutMock.class, new ClaudeMock(500, annaFromGlobex()));

        Test.startTest();
        Messaging.InboundEmailResult result = new AiEmailToLeadHandler().handleInboundEmail(
            email('Hello', 'Body', 'x@example.com', 'X'), new Messaging.InboundEnvelope());
        Test.stopTest();

        Assert.isTrue(result.success);
        Assert.areEqual(0, [SELECT COUNT() FROM Lead]);
    }

    @IsTest
    static void invocable_createsLeadFromText() {
        Test.setMock(HttpCalloutMock.class, new ClaudeMock(annaFromGlobex()));
        TextToLeadAction.Request req = new TextToLeadAction.Request();
        req.text = 'Hi, I\'m Anna from Globex, we need 50 licenses by March.';

        Test.startTest();
        List<EmailLeadService.Result> results = TextToLeadAction.create(new List<TextToLeadAction.Request>{ req });
        Test.stopTest();

        Assert.areEqual('created', results[0].action);
        Assert.areEqual(Lead.SObjectType, results[0].recordId.getSObjectType());
    }

    @IsTest
    static void schema_requiresEveryProperty() {
        Map<String, Object> schema = EmailLeadService.leadSchema();
        Assert.areEqual(
            ((Map<String, Object>) schema.get('properties')).size(),
            ((List<String>) schema.get('required')).size());
    }
}
