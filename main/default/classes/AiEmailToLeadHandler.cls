/**
 * AiEmailToLeadHandler
 *
 * Email Service handler: every email sent to the service address is turned into
 * a Lead (or a follow-up Task on an existing one) by EmailLeadService.
 *
 * Setup → Email Services → New Email Service → Apex Class: AiEmailToLeadHandler.
 */
global with sharing class AiEmailToLeadHandler implements Messaging.InboundEmailHandler {

    global Messaging.InboundEmailResult handleInboundEmail(Messaging.InboundEmail email, Messaging.InboundEnvelope envelope) {
        Messaging.InboundEmailResult result = new Messaging.InboundEmailResult();
        // Always report success so the sender never gets a bounce from an AI or validation problem.
        result.success = true;

        try {
            String body = String.isNotBlank(email.plainTextBody)
                ? email.plainTextBody
                : (email.htmlBody == null ? '' : email.htmlBody.stripHtmlTags());
            EmailLeadService.process(email.subject, body, email.fromAddress, email.fromName);
        } catch (Exception e) {
            System.debug(LoggingLevel.ERROR, 'AI email-to-lead failed for "' + email.subject + '": ' + e.getMessage());
        }
        return result;
    }
}
