/**
 * TextToLeadAction
 *
 * Invocable action "Create Lead from Text with AI": paste an email or chat
 * message in a screen flow and get a Lead.
 */
public with sharing class TextToLeadAction {

    public class Request {
        @InvocableVariable(required=true label='Text' description='The email or message text.')
        public String text;

        @InvocableVariable(label='Sender email' description='Used if the text contains no valid email.')
        public String senderEmail;

        @InvocableVariable(label='Subject')
        public String subject;
    }

    @InvocableMethod(
        label='Create Lead from Text with AI'
        description='Extracts lead details from text with Claude and creates a Lead, or a Task on an existing one.'
        category='AI'
        callout=true
    )
    public static List<EmailLeadService.Result> create(List<Request> requests) {
        List<EmailLeadService.Result> results = new List<EmailLeadService.Result>();
        for (Request req : requests) {
            results.add(EmailLeadService.process(
                String.isBlank(req.subject) ? 'Pasted text' : req.subject, req.text, req.senderEmail, null));
        }
        return results;
    }
}
