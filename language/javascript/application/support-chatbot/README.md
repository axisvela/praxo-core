# JavaScript Support Chatbot

A JavaScript support-chatbot reference application that reads one fixed ticket, answers with a review-only drafted reply, and never sends a message. The chatbot uses the TypeScript Core from Node ESM.

## Ecosystem Fit

Node.js ESM host; HTTP/chat UI seam. Identity, ticket/portfolio data, approval, and effects stay with the host.

## Verification

```bash
node language/javascript/application/support-chatbot/test/run_tests.mjs
```

## Limits

Fixed fixtures and deterministic models. No live provider, real customer/portfolio data, durable store, trade execution, message send, production identity, or portfolio acceptance.
