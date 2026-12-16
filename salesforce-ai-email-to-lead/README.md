# AI Email-to-Lead for Salesforce (Claude + Apex)

Turn sales emails into clean Leads automatically. Claude reads the email, Apex validates every value, and an audit log records exactly what the AI wrote.

> **From:** Anna Kowalska &lt;anna@globex.example&gt;
> **Subject:** Licenses
> Hi, I'm Anna from Globex, IT Manager. We need 50 Enterprise licenses by March. Call me at +48 22 555 0100.

becomes:

| Lead field | Value |
|---|---|
| First / Last Name | Anna Kowalska |
| Company | Globex |
| Title | IT Manager |
| Email / Phone | anna@globex.example, +48 22 555 0100 |
| Lead Source | Email |
| Description | AI summary · Interested in: Enterprise licenses · Quantity: 50 · Timeline: by March |

## Safe by design

1. **Structured Outputs.** Claude answers with `output_config.format = json_schema`, so the response always matches the schema: every property required, no extra properties. There is no free text to parse.
2. **Field whitelist.** Only six Lead fields can be set from AI output (`FIELD_MAP`). Anything else the AI might return is ignored; it can never write Annual Revenue, Owner or Status.
3. **Validation.** Emails must be valid (otherwise the sender's address is used), text is cut to each field's length, required fields get safe defaults (`[Not provided]`), and Lead Source is set only if `Email` is an active value in your org.
4. **No duplicates.** If a Lead or Contact with the same email exists, a follow-up Task is added to it instead of creating a new Lead.
5. **Not every email is a lead.** Spam, newsletters, invoices, job applications and support requests are recognized and ignored.
6. **Audit log.** Every value the AI sets is stored in `AI_Change_Log__c`: record, field, value, source email, action and model.
7. **No bounces.** If Claude or validation fails, the email service still reports success and logs the error, so senders never get an error reply.

## How it works

```
Email ──► Email Service ──► AiEmailToLeadHandler ──► EmailLeadService
                                                        │ 1. Claude (Structured Outputs) → JSON
                                                        │ 2. whitelist + validation       → Lead
                                                        │ 3. duplicate check              → Task on existing record
                                                        ▼ 4. insert (USER_MODE)           → AI_Change_Log__c rows
```

## Setup

### 1. Deploy

```bash
sf org login web --alias my-org
sf project deploy start --target-org my-org
sf org assign permset --name AI_Email_To_Lead --target-org my-org
```

### 2. Connect Claude with a Named Credential

1. **External Credential** `Anthropic`: protocol **Custom**, principal `ApiKeyPrincipal` with parameter `ApiKey` = your Anthropic API key, custom header `x-api-key` = `{!$Credential.Anthropic.ApiKey}`.
2. **Named Credential** `Anthropic`: URL `https://api.anthropic.com`, Generate Authorization Header unchecked, Allow Formulas in HTTP Header checked.
3. Add **External Credential Principal Access** for `Anthropic - ApiKeyPrincipal` to the `AI_Email_To_Lead` permission set.

### 3. Create the Email Service

Setup → **Email Services** → **New Email Service**:

- Apex Class: **AiEmailToLeadHandler**
- Accept Email From: leave empty, or limit to your domains
- Active: checked

Then **New Email Address**, choose a **Context User** who has the `AI_Email_To_Lead` permission set, and copy the generated address. Forward your sales inbox (for example sales@yourcompany.com) to it.

### 4. Try it

Send an email like the example above to the service address, then open **Leads** and the **AI Change Logs** tab.

## Also usable from Flow

The invocable action **Create Lead from Text with AI** takes pasted text (an email, a chat message, notes from a call) and returns the action (`created`, `existing` or `ignored`), the record Id and the AI summary.

## Run the tests

```bash
sf apex run test --class-names EmailToLeadTest --result-format human --target-org my-org
```

Covered: new Lead with audit log, duplicate → Task, non-sales email ignored, invalid AI email → sender's address, missing required fields → defaults, over-long values cut, fields outside the whitelist never set, API error → no bounce and no Lead, the Flow action, and the strict schema.

## Customize

- **More fields:** add a property to `leadSchema()` and a line to `FIELD_MAP`. Nothing else can be written.
- **Opportunities instead of Leads:** the same pattern works for creating Opportunities from existing Contacts' emails.
- **Model:** `ClaudeClient.DEFAULT_MODEL`. Check [docs.claude.com](https://docs.claude.com) for current model names.

## Data notice

Email contents are sent to the Anthropic API for extraction. Make sure this fits your company's data and privacy policies.

## License

MIT. See [LICENSE](LICENSE).

---

Built by **[Secret Agent 24](https://secretagent24.com)**: Salesforce consulting, Agentforce and AI integrations.

*Salesforce is a trademark of Salesforce, Inc. Claude is a trademark of Anthropic. This project is independent and not affiliated with either company.*
