/**
 * EmailLeadService
 *
 * Turns a sales email into a Lead with Claude, safely:
 *
 * 1. Claude extracts the data with Structured Outputs (output_config.format = json_schema),
 *    so the answer always matches LEAD_SCHEMA. No free text to parse.
 * 2. Only whitelisted fields are written (FIELD_MAP). The AI cannot touch any other field.
 * 3. Every value is validated: emails checked, text cut to the field length,
 *    required fields filled with safe defaults, picklist values checked against the org.
 * 4. If a Lead or Contact with the same email already exists, no duplicate is created:
 *    a follow-up Task is added to the existing record instead.
 * 5. Every field the AI sets is written to AI_Change_Log__c (audit log).
 */
public with sharing class EmailLeadService {

    public class Result {
        @InvocableVariable(label='Action' description='created, existing or ignored')
        public String action;

        @InvocableVariable(label='Record Id' description='The new Lead, or the existing Lead or Contact')
        public Id recordId;

        @InvocableVariable(label='Summary')
        public String summary;
    }

    /** AI output key → Lead field. Only these fields can ever be set from AI output. */
    @TestVisible
    private static final Map<String, Schema.SObjectField> FIELD_MAP = new Map<String, Schema.SObjectField>{
        'first_name' => Lead.FirstName,
        'last_name' => Lead.LastName,
        'company' => Lead.Company,
        'email' => Lead.Email,
        'phone' => Lead.Phone,
        'title' => Lead.Title
    };

    private static final Pattern EMAIL_PATTERN = Pattern.compile('^[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}$');

    @TestVisible
    private static final String SYSTEM_PROMPT =
        'You read emails sent to a company\'s sales inbox and extract lead information. ' +
        'Use only information written in the email; never invent values. ' +
        'Use an empty string for any text you cannot find, and 0 for an unknown quantity. ' +
        'Set is_sales_inquiry to false for spam, newsletters, invoices, job applications and support requests. ' +
        'summary is one or two sentences describing what the sender wants.';

    /** JSON Schema for Structured Outputs: every property required, nothing extra allowed. */
    @TestVisible
    private static Map<String, Object> leadSchema() {
        Map<String, Object> properties = new Map<String, Object>{
            'is_sales_inquiry' => new Map<String, Object>{ 'type' => 'boolean' },
            'first_name' => new Map<String, Object>{ 'type' => 'string' },
            'last_name' => new Map<String, Object>{ 'type' => 'string' },
            'company' => new Map<String, Object>{ 'type' => 'string' },
            'email' => new Map<String, Object>{ 'type' => 'string' },
            'phone' => new Map<String, Object>{ 'type' => 'string' },
            'title' => new Map<String, Object>{ 'type' => 'string' },
            'product_interest' => new Map<String, Object>{ 'type' => 'string' },
            'quantity' => new Map<String, Object>{ 'type' => 'integer' },
            'timeline' => new Map<String, Object>{ 'type' => 'string' },
            'summary' => new Map<String, Object>{ 'type' => 'string' }
        };
        return new Map<String, Object>{
            'type' => 'object',
            'properties' => properties,
            'required' => new List<String>(properties.keySet()),
            'additionalProperties' => false
        };
    }

    /**
     * Processes one email. Makes the Claude callout first, then all DML.
     */
    public static Result process(String subject, String body, String fromAddress, String fromName) {
        Map<String, Object> extracted = extract(subject, body, fromAddress, fromName);
        Result result = new Result();
        result.summary = asText(extracted.get('summary'));

        Boolean isSalesInquiry = (extracted.get('is_sales_inquiry') instanceof Boolean)
            && (Boolean) extracted.get('is_sales_inquiry');
        if (!isSalesInquiry) {
            result.action = 'ignored';
            AiChangeLog.add(null, 'Lead', 'is_sales_inquiry', 'false', subject, 'ignored');
            AiChangeLog.save();
            return result;
        }

        Lead lead = buildLead(extracted, subject, fromAddress, fromName);

        // Duplicate check on email: update the existing record's activity instead.
        Id existingId = findExisting(lead.Email);
        if (existingId != null) {
            insertFollowUpTask(existingId, subject, result.summary);
            result.action = 'existing';
            result.recordId = existingId;
            AiChangeLog.add(existingId, existingId.getSObjectType().getDescribe().getName(),
                'Task', 'Follow-up from email: ' + subject, subject, 'existing');
            AiChangeLog.save();
            return result;
        }

        Database.insert(lead, true, AccessLevel.USER_MODE);
        result.action = 'created';
        result.recordId = lead.Id;

        for (String field : lead.getPopulatedFieldsAsMap().keySet()) {
            if (field != 'Id') {
                AiChangeLog.add(lead.Id, 'Lead', field, String.valueOf(lead.get(field)), subject, 'created');
            }
        }
        AiChangeLog.save();
        return result;
    }

    /** Asks Claude for the structured lead data. */
    @TestVisible
    private static Map<String, Object> extract(String subject, String body, String fromAddress, String fromName) {
        String emailText =
            'From: ' + (String.isBlank(fromName) ? '' : fromName + ' ') + '<' + fromAddress + '>\n' +
            'Subject: ' + subject + '\n\n' +
            (body == null ? '' : body.left(20000));

        Map<String, Object> response = ClaudeClient.send(new Map<String, Object>{
            'system' => SYSTEM_PROMPT,
            'messages' => new List<Object>{
                new Map<String, Object>{ 'role' => 'user', 'content' => emailText }
            },
            'output_config' => new Map<String, Object>{
                'format' => new Map<String, Object>{ 'type' => 'json_schema', 'schema' => leadSchema() }
            }
        });
        return (Map<String, Object>) JSON.deserializeUntyped(ClaudeClient.text(response));
    }

    /**
     * Maps and validates the AI output. Only FIELD_MAP fields are copied; everything else
     * goes into the Description as plain text.
     */
    @TestVisible
    private static Lead buildLead(Map<String, Object> extracted, String subject, String fromAddress, String fromName) {
        Lead lead = new Lead();
        for (String key : FIELD_MAP.keySet()) {
            Schema.DescribeFieldResult describe = FIELD_MAP.get(key).getDescribe();
            String value = asText(extracted.get(key));
            if (String.isNotBlank(value) && describe.isCreateable()) {
                lead.put(describe.getName(), value.left(describe.getLength()));
            }
        }

        // Email: must be valid; otherwise use the sender's address.
        if (lead.Email == null || !EMAIL_PATTERN.matcher(lead.Email).matches()) {
            lead.Email = (fromAddress != null && EMAIL_PATTERN.matcher(fromAddress).matches()) ? fromAddress : null;
        }
        // Required fields get safe defaults instead of failing the insert.
        if (String.isBlank(lead.LastName)) {
            lead.LastName = String.isNotBlank(fromName) ? fromName.substringAfterLast(' ').left(80) : '[Unknown]';
            if (String.isBlank(lead.LastName)) {
                lead.LastName = fromName.left(80);
            }
        }
        if (String.isBlank(lead.Company)) {
            lead.Company = '[Not provided]';
        }

        String leadSource = validPicklistValue(Lead.LeadSource, 'Email');
        if (leadSource != null) {
            lead.LeadSource = leadSource;
        }

        List<String> details = new List<String>{ 'AI summary: ' + asText(extracted.get('summary')) };
        if (String.isNotBlank(asText(extracted.get('product_interest')))) {
            details.add('Interested in: ' + asText(extracted.get('product_interest')));
        }
        Integer quantity = asInteger(extracted.get('quantity'));
        if (quantity != null && quantity > 0) {
            details.add('Quantity: ' + quantity);
        }
        if (String.isNotBlank(asText(extracted.get('timeline')))) {
            details.add('Timeline: ' + asText(extracted.get('timeline')));
        }
        details.add('Source email: ' + subject);
        lead.Description = String.join(details, '\n').left(32000);
        return lead;
    }

    @TestVisible
    private static Id findExisting(String email) {
        if (String.isBlank(email)) {
            return null;
        }
        List<Lead> leads = [SELECT Id FROM Lead WHERE Email = :email AND IsConverted = false WITH USER_MODE LIMIT 1];
        if (!leads.isEmpty()) {
            return leads[0].Id;
        }
        List<Contact> contacts = [SELECT Id FROM Contact WHERE Email = :email WITH USER_MODE LIMIT 1];
        return contacts.isEmpty() ? null : contacts[0].Id;
    }

    private static void insertFollowUpTask(Id whoId, String subject, String summary) {
        Database.insert(new Task(
            WhoId = whoId,
            Subject = ('New email: ' + subject).left(255),
            Description = summary,
            ActivityDate = Date.today().addDays(1)
        ), true, AccessLevel.USER_MODE);
    }

    /** Returns the value if it is an active value of the picklist, otherwise null. */
    @TestVisible
    private static String validPicklistValue(Schema.SObjectField field, String value) {
        for (Schema.PicklistEntry entry : field.getDescribe().getPicklistValues()) {
            if (entry.isActive() && entry.getValue() == value) {
                return value;
            }
        }
        return null;
    }

    private static String asText(Object value) {
        return value == null ? '' : String.valueOf(value).trim();
    }

    private static Integer asInteger(Object value) {
        try {
            return value == null ? null : Integer.valueOf(value);
        } catch (Exception e) {
            return null;
        }
    }
}
