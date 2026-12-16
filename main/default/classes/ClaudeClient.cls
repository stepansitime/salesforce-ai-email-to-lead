/**
 * ClaudeClient
 *
 * Thin client for the Anthropic Messages API, authenticated by the
 * Named Credential "Anthropic" (no API key in code).
 */
public with sharing class ClaudeClient {

    public class ClaudeException extends Exception {}

    /** Check https://docs.claude.com for current model names. */
    public static final String DEFAULT_MODEL = 'claude-sonnet-5-5';
    public static final Integer DEFAULT_MAX_TOKENS = 1024;

    private static final String ANTHROPIC_VERSION = '2023-06-01';
    private static final Integer TIMEOUT_MS = 120000;

    /**
     * Sends a Messages API request and returns the parsed response.
     * Fills in model and max_tokens when the body does not set them.
     */
    public static Map<String, Object> send(Map<String, Object> body) {
        if (!body.containsKey('model')) {
            body.put('model', DEFAULT_MODEL);
        }
        if (!body.containsKey('max_tokens')) {
            body.put('max_tokens', DEFAULT_MAX_TOKENS);
        }

        HttpRequest request = new HttpRequest();
        request.setEndpoint('callout:Anthropic/v1/messages');
        request.setMethod('POST');
        request.setHeader('Content-Type', 'application/json');
        request.setHeader('anthropic-version', ANTHROPIC_VERSION);
        request.setTimeout(TIMEOUT_MS);
        request.setBody(JSON.serialize(body));

        HttpResponse response = new Http().send(request);
        if (response.getStatusCode() != 200) {
            throw new ClaudeException(
                'Claude API returned ' + response.getStatusCode() + ': ' + response.getBody().left(500));
        }
        return (Map<String, Object>) JSON.deserializeUntyped(response.getBody());
    }

    /** Joins the text blocks of a response. */
    public static String text(Map<String, Object> response) {
        List<String> parts = new List<String>();
        for (Object block : (List<Object>) response.get('content')) {
            Map<String, Object> item = (Map<String, Object>) block;
            if ('text'.equals(item.get('type'))) {
                parts.add((String) item.get('text'));
            }
        }
        return String.join(parts, '\n').trim();
    }
}
