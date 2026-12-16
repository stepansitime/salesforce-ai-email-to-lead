/**
 * AiChangeLog
 *
 * Audit log of every value the AI writes. One AI_Change_Log__c row per field.
 * Rows are collected in memory and saved with one DML statement.
 *
 * The log is written in system mode on purpose: the audit trail must be complete
 * even when the running user cannot see the log object.
 */
public without sharing class AiChangeLog {

    private static List<AI_Change_Log__c> pending = new List<AI_Change_Log__c>();

    public static void add(Id recordId, String objectName, String fieldName, String newValue, String source, String action) {
        pending.add(new AI_Change_Log__c(
            Record_Id__c = recordId,
            Object_Name__c = objectName == null ? null : objectName.left(80),
            Field_Name__c = fieldName == null ? null : fieldName.left(80),
            New_Value__c = newValue == null ? null : newValue.left(32000),
            Source__c = source == null ? null : source.left(255),
            Action__c = action,
            Model__c = ClaudeClient.DEFAULT_MODEL
        ));
    }

    public static void save() {
        if (!pending.isEmpty()) {
            insert pending;
            pending = new List<AI_Change_Log__c>();
        }
    }
}
